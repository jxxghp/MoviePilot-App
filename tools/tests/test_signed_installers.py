"""覆盖本地签名打包的设备范围和 Apple 描述文件选择。"""

from contextlib import nullcontext
from datetime import datetime
from hashlib import sha1
import io
import json
import os
from pathlib import Path
import plistlib
import runpy
import tempfile
import unittest
from unittest.mock import Mock, patch
import zipfile


TOOLS = Path(__file__).resolve().parents[1]
PACKAGER = runpy.run_path(str(TOOLS / 'build-signed-installers.py'))
HELPER = PACKAGER['load_helper'](TOOLS / 'harmony/build-appgallery.py')


class SignedInstallerTests(unittest.TestCase):
    """检查两种鸿蒙产物，以及 Apple 证书与不同设备描述文件的匹配。"""

    def test_harmony_push_profile(self):
        """发布 Profile 必须属于商店应用，并显式具备 Push Kit 空对象授权。"""
        profile = {'type': 'release', 'bundle-info': {'bundle-name': HELPER.BUNDLE},
                   'app-services-capabilities': {'com.huawei.service.push.base_service': {}}}
        with patch.object(HELPER.subprocess, 'run') as run:
            run.return_value.stdout = json.dumps(profile)
            HELPER.verify_push_profile(Path('release.p7b'))
            for change, message in [({'type': 'debug'}, '发布 Profile'),
                                    ({'bundle-info': {'bundle-name': 'other'}}, '发布 Profile'),
                                    ({'app-services-capabilities': {}}, 'Push Kit')]:
                with self.subTest(change=change), self.assertRaisesRegex(ValueError, message):
                    run.return_value.stdout = json.dumps({**profile, **change})
                    HELPER.verify_push_profile(Path('release.p7b'))

    def harmony_package(self, devices, actual_devices=None):
        """生成内存 APP，可让模块设备声明和外层声明不一致。"""
        data = io.BytesIO()
        app = {'bundleName': HELPER.BUNDLE, 'versionName': '2.2.2', 'versionCode': 2020263}
        with zipfile.ZipFile(data, 'w') as package:
            package.writestr('pack.info', json.dumps({'summary': {
                'app': {'bundleName': HELPER.BUNDLE, 'version': {'name': '2.2.2', 'code': 2020263}},
                'modules': [{'distro': {'moduleName': name}, 'deviceType': types} for name, types in devices.items()],
            }}))
            for name, types in devices.items():
                hap_data = io.BytesIO()
                with zipfile.ZipFile(hap_data, 'w') as hap:
                    hap.writestr('module.json', json.dumps({'app': app, 'module': {
                        'name': name, 'type': 'entry', 'deviceTypes': (actual_devices or {}).get(name, types),
                        'abilities': [{'skills': [{'domainVerify': True, 'uris': [
                            {'scheme': 'https', 'host': 'movie-pilot.org'},
                        ]}]}],
                    }}))
                    hap.writestr('ets/modules.abc', b'clientDataJSON')
                    hap.writestr('libs/arm64-v8a/libmoviepilot_core_ohos.so', b'ELF')
                package.writestr(f'{name}-default.hap', hap_data.getvalue())
        return data

    def test_harmony_devices(self):
        """双入口只用于合包，且智慧屏入口不能声明手机。"""
        mobile = {'entry': ['phone', 'tablet']}
        complete = {**mobile, 'tv_entry': ['tv']}
        verify = PACKAGER['verify_harmony']
        verify(self.harmony_package(complete), HELPER, 'all', '2.2.2', 2020263)
        verify(self.harmony_package(mobile), HELPER, 'mobile', '2.2.2', 2020263)
        with self.assertRaisesRegex(ValueError, '入口和设备声明'):
            verify(self.harmony_package(complete), HELPER, 'mobile', '2.2.2', 2020263)
        with self.assertRaisesRegex(ValueError, 'tv_entry'):
            mixed = self.harmony_package(complete, {'tv_entry': ['phone', 'tv']})
            verify(mixed, HELPER, 'all', '2.2.2', 2020263)

    def test_tvos_uses_tvos_profiles_for_app_and_extension(self):
        """即使 iOS 描述文件使用同一包名与证书，也必须选择 tvOS 描述文件。"""
        team, cert = 'TESTTEAM12', b'certificate fixture'
        fingerprint = sha1(cert).hexdigest().upper()
        profiles = []
        for platform in ('iOS', 'tvOS'):
            for name, suffix in PACKAGER['APPLE_TARGETS']['tvos'].items():
                profiles.append((Path(platform) / name, {
                    'Platform': [platform], 'TeamIdentifier': [team], 'DeveloperCertificates': [cert],
                    'ExpirationDate': datetime(2099, 1, 1), 'UUID': f'{platform}-{name}',
                    'Entitlements': {
                        'application-identifier': f'{team}.{PACKAGER["APPLE_BUNDLE"]}{suffix}',
                        'get-task-allow': False, 'beta-reports-active': True,
                        PACKAGER['GROUP']: [PACKAGER['GROUPS']['tvos']],
                    },
                }))
        _, _, chosen = PACKAGER['select_signing']('tvos', profiles, [(fingerprint, f'Apple Distribution: Fixture ({team})')], team)
        self.assertEqual({path.parent.name for path, _ in chosen.values()}, {'tvOS'})
        self.assertEqual(set(chosen), {'MoviePilotTV', 'MoviePilotTVTopShelf'})

    def test_apple_upload_uses_matching_archive(self):
        """上传与导出使用同一平台和团队，不覆盖本地选项或调整构建号。"""
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            local = stage / 'tvos-ExportOptions.plist'
            options = {'destination': 'export', 'teamID': 'TESTTEAM12', 'method': 'app-store-connect'}
            local.write_bytes(plistlib.dumps(options))
            ipa = stage / 'example-tvos.ipa'
            with patch('subprocess.run', return_value=Mock(returncode=0)) as run:
                PACKAGER['upload_apple'](stage, 'tvos', ipa, None)
            command, = run.call_args.args
            self.assertEqual(command[:2], ['xcodebuild', '-exportArchive'])
            self.assertEqual(command[command.index('-archivePath') + 1], ipa.with_suffix('.xcarchive'))
            upload = PACKAGER['read_plist'](command[command.index('-exportOptionsPlist') + 1])
            self.assertEqual(upload, dict(options, destination='upload', manageAppVersionAndBuildNumber=False))
            self.assertEqual(PACKAGER['read_plist'](local), options)

    def test_apple_key_upload_failure_is_not_retried(self):
        """密钥模式只传入 IPA 和密钥路径，失败后不切换身份重复提交。"""
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            ipa = stage / 'example-ios.ipa'
            path = stage / 'AuthKey_EXAMPLE.p8'
            path.touch()
            with patch.dict(os.environ, {'MOVIEPILOT_ASC_KEY_PATH': str(path), 'MOVIEPILOT_ASC_ISSUER_ID': 'test'}):
                key = PACKAGER['apple_upload_key']()
            with patch('subprocess.run', return_value=Mock(returncode=1)) as run:
                with self.assertRaisesRegex(RuntimeError, '上传未确认'):
                    PACKAGER['upload_apple'](stage, 'ios', ipa, key)
            run.assert_called_once()
            command, = run.call_args.args
            self.assertEqual(command[:4], ['xcrun', 'altool', '--upload-package', ipa])
            self.assertIn(path.resolve(), command)

    def test_upload_is_opt_in_and_apple_only(self):
        """默认仅打包，显式上传只处理 Apple，打包中途失败不上传。"""
        main = PACKAGER['main']
        for args, fail, expected in [([], False, []), (['--upload-apple'], False, ['ios', 'tvos']),
                                     (['--upload-apple', '--platform', 'tvos', '--platform', 'harmony'], False, ['tvos']),
                                     (['--upload-apple'], True, [])]:
            with self.subTest(args=args, fail=fail), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                ipa = root / 'example.ipa'
                ipa.touch()
                upload = Mock()
                source = Mock(return_value=nullcontext((TOOLS.parent, 'abcdef')))
                overrides = dict(EXTERNAL=root, CACHE=root, apple_team=Mock(return_value='TESTTEAM12'),
                                 apple_signing=Mock(return_value={'ios': (), 'tvos': ()}), apple_upload_key=Mock(),
                                 harmony_keys=Mock(), harmony_environment=Mock(), build_harmony=Mock(return_value=ipa),
                                 build_source=source, upload_apple=upload,
                                 build_apple=Mock(side_effect=[ipa, ValueError('校验失败') if fail else ipa]))
                with patch.dict(main.__globals__, overrides), patch('sys.argv', ['build', *args]), \
                        patch.object(Path, 'is_relative_to', return_value=True), patch.dict(os.environ), \
                        patch('os.umask'), patch('signal.signal'):
                    if fail:
                        with self.assertRaisesRegex(ValueError, '校验失败'):
                            main()
                    else:
                        main()
                self.assertEqual([call.args[1] for call in upload.call_args_list], expected)
