"""本机 MoviePilot + Emby 实播前检查。只输出能力和回执，不保存账号、媒体标识或播放地址。"""

import argparse
import getpass
import http.cookiejar
import json
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urljoin, urlsplit
from urllib.request import HTTPRedirectHandler, HTTPCookieProcessor, ProxyHandler, Request, build_opener


class NoRedirect(HTTPRedirectHandler):
    """阻止鉴权头随重定向跨站转发。"""

    def redirect_request(self, *args):
        """重定向由人工核对，检查器不跟随。"""
        return None


class Check:
    """只向本机实例发送登录凭据和资源 Cookie，媒体直连使用独立请求。"""

    def __init__(self, port, user):
        """按手机客户端流程登录并换取资源 Cookie。"""
        self.base = f'http://127.0.0.1:{port}/api/v1/'
        self.local = build_opener(ProxyHandler({}), NoRedirect(), HTTPCookieProcessor(http.cookiejar.CookieJar()))
        self.direct = build_opener(ProxyHandler({}), NoRedirect())
        body = urlencode(dict(username=user, password=getpass.getpass())).encode()
        with self.local.open(self.base + 'login/access-token', body, timeout=12) as response:
            self.auth = {'Authorization': 'Bearer ' + json.load(response)['access_token']}
        with self.local.open(Request(self.base + 'media/source', headers=self.auth), timeout=12):
            pass

    def api(self, path, body=None, **query):
        """兼容裸响应和统一响应体，拒绝将业务失败当作空库。"""
        url = self.base + 'mediaserver/' + path + '?' + urlencode(query)
        data = json.dumps(body).encode() if body else None
        req = Request(url, data, {**self.auth, 'Content-Type': 'application/json'})
        with self.local.open(req, timeout=20) as response:
            value = json.load(response)
        if isinstance(value, dict):
            if value.get('success') is False:
                raise ValueError(path)
            return value.get('data', value)
        return value

    def read_route(self, route):
        """分别验证直连和代理能读取视频字节，限制读取量并拒绝登录页。"""
        url = urljoin(self.base, route['url'])
        headers = dict(route.get('headers') or {})
        client = self.direct
        if route['kind'] == 'mp_proxy':
            if urlsplit(url)[:2] != urlsplit(self.base)[:2]:
                raise ValueError('origin')
            client = self.local
            headers.update(self.auth)
        headers['Range'] = 'bytes=0-4095'
        try:
            with client.open(Request(url, headers=headers), timeout=12) as response:
                sample = response.read(4096)
                valid = len(sample) == 4096 and response.headers.get_content_type().startswith(('video/', 'application/octet-stream'))
                print(route['kind'], response.status, len(sample), 'OK' if valid else 'invalid')
                return valid
        except (URLError, TimeoutError) as error:
            print(route['kind'], getattr(error, 'code', type(error).__name__))
            return False

    def progress(self, stream):
        """仅用有断点的样本原位置验证会话顺序及停播后回读，不推进观看位置。"""
        position = stream.get('resume_position_ms') or 0
        if not position or not stream.get('play_session_id'):
            return False
        fields = ('server', 'item_id', 'media_source_id', 'play_session_id', 'duration_ms')
        payload = {key: stream[key] for key in fields}
        events = [('started', 'Start'), ('paused', 'Pause'), ('stopped', 'Stop')]
        ok = True
        for seq, (state, event) in enumerate(events, 1):
            result = self.api('progress', dict(payload, position_ms=position, seq=seq, state=state,
                                               event_name=event, is_paused=seq > 1, device_name='TV check', platform='Web'))
            print(state, result.get('mode'), result.get('reported'))
            ok &= result.get('reported') is True
        fresh = self.api('detail', server=stream['server'], itemid=stream['item_id'])
        same = abs((fresh.get('resume_position_ms') or 0) - position) < 1000
        print('resume unchanged', same)
        return ok and same

    def run(self, progress):
        """从电影和剧集库选择样本，验证详情、整季、多集清单、路由与可选的进度回传。"""
        server = next(c['name'] for c in self.api('clients') if c['type'].lower() == 'emby')
        libraries = self.api('library', server=server, hidden='true')
        print('Emby libraries', len(libraries))
        verified = set()
        for lib in libraries:
            page = self.api('browse', server=server, library_id=lib.get('item_id') or lib['id'], limit=20)
            for item in page['items']:
                kind = item['item_type'].lower()
                if kind not in ('series', 'movie') or kind in verified:
                    continue
                detail = self.api('detail', server=server, itemid=item['item_id'])
                ids = [detail['item_id']]
                if kind == 'series':
                    seasons = self.api('seasons', server=server, itemid=ids[0])
                    if not seasons:
                        continue
                    episodes = self.api('season-episodes', server=server, itemid=ids[0], season_id=seasons[0]['item_id'])
                    ids = [ep['item_id'] for ep in episodes[:2]]
                    if len(set(ids)) != 2:
                        continue
                for item_id in ids:
                    stream = self.api('stream-info', server=server, itemid=item_id)
                    print(kind, 'subtitles', len(stream.get('subtitles') or []), 'resume', bool(stream.get('resume_position_ms')))
                    routes = {r['kind']: r for r in stream['playback_routes']}
                    results = [self.read_route(routes[k]) for k in ('server_lan', 'mp_proxy') if k in routes]
                    if len(results) != 2 or not all(results):
                        return False
                verified.add(kind)
        if progress:
            for entry in self.api('playing', server=server):
                item_id = entry.get('item_id') or entry.get('itemid') or entry.get('id')
                if item_id:
                    stream = self.api('stream-info', server=server, itemid=item_id)
                    if stream.get('resume_position_ms'):
                        return self.progress(stream) and len(verified) == 2
            print('no resume sample')
            return False
        return len(verified) == 2


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', type=int, default=3000)
    parser.add_argument('--user', required=True)
    parser.add_argument('--progress', action='store_true', help='在继续观看样本原位置回传起播、暂停、停止，可能刷新观看时间')
    args = parser.parse_args()
    try:
        passed = Check(args.port, args.user).run(args.progress)
    except (HTTPError, URLError, TimeoutError, ValueError, KeyError, TypeError, StopIteration) as error:
        print('check failed', type(error).__name__, getattr(error, 'code', ''))
        passed = False
    raise SystemExit(0 if passed else 1)
