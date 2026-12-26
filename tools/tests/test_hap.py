"""覆盖发行 HAP 与商店 APP 的实际编译产物边界，不模拟系统认证成功。"""

import importlib.util
import io
import json
import tempfile
import unittest
import zipfile
from pathlib import Path


def load_tool(name, filename):
    """从仓库加载实际发行校验器，避免另写一份待测规则。"""
    spec = importlib.util.spec_from_file_location(name, Path(__file__).parents[1] / 'harmony' / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


VERIFY = load_tool('verify_hap', 'verify-hap.py')
MARKET = load_tool('build_appgallery', 'build-appgallery.py')


class HarmonyPayloadTests(unittest.TestCase):
    """旧 SDK 字段即使通过源码测试也不能冒充已修复的发行二进制。"""

    def test_rejects_old_field_in_actual_compiled_payload(self):
        """新标准字段必须实际存在于字节码，而非仅存在于旁边的源码或报告。"""
        VERIFY.verify_native_passkey_abc(b'bytecode\x00clientDataJSON\x00')
        with self.assertRaises(ValueError):
            VERIFY.verify_native_passkey_abc(b'bytecode\x00clientDataJson\x00')

    def test_market_identity_domain_and_protocol_are_checked_together(self):
        """商店变体须声明手机与平板（排除 2in1/tv），并保留独立身份、域名验证与已修复的嵌套 HAP。"""
        with tempfile.TemporaryDirectory() as directory:
            package = Path(directory) / 'market.app'
            for bundle, domain, bytecode, devices, valid in [
                ('com.moviepilot.client', 'movie-pilot.org', b'clientDataJSON', ['phone', 'tablet'], True),
                ('com.moviepilot.app', 'movie-pilot.org', b'clientDataJSON', ['phone', 'tablet'], False),
                ('com.moviepilot.client', 'other.example', b'clientDataJSON', ['phone', 'tablet'], False),
                ('com.moviepilot.client', 'movie-pilot.org', b'clientDataJson', ['phone', 'tablet'], False),
                ('com.moviepilot.client', 'movie-pilot.org', b'clientDataJSON', ['phone'], False),
                ('com.moviepilot.client', 'movie-pilot.org', b'clientDataJSON', ['phone', 'tablet', '2in1'], False),
                ('com.moviepilot.client', 'movie-pilot.org', b'clientDataJSON', ['phone', '2in1'], False),
            ]:
                hap_bytes = io.BytesIO()
                with zipfile.ZipFile(hap_bytes, 'w') as hap:
                    hap.writestr('module.json', json.dumps({
                        'app': {'bundleName': bundle, 'versionName': '2.0.18'},
                        'module': {'deviceTypes': devices, 'abilities': [{'skills': [{'domainVerify': True, 'uris': [
                            {'scheme': 'https', 'host': domain}]}]}]},
                    }))
                    hap.writestr('ets/modules.abc', bytecode)
                with zipfile.ZipFile(package, 'w') as app:
                    app.writestr('entry.hap', hap_bytes.getvalue())
                with self.subTest(bundle=bundle, domain=domain, devices=devices, valid=valid):
                    if valid:
                        MARKET.verify_market_payload(package, '2.0.18')
                    else:
                        with self.assertRaises(ValueError):
                            MARKET.verify_market_payload(package, '2.0.18')

    def test_verify_tv_hap_requires_strict_tv_device_type(self):
        """鸿蒙智慧屏独立 HAP 必须限定 module=tv_entry 且 deviceTypes=['tv']。"""
        with tempfile.TemporaryDirectory() as directory:
            valid_tv_hap = Path(directory) / 'tv-valid.hap'
            invalid_tv_hap = Path(directory) / 'tv-mixed.hap'
            for path, devices in [(valid_tv_hap, ['tv']), (invalid_tv_hap, ['tv', 'phone'])]:
                with zipfile.ZipFile(path, 'w') as zf:
                    zf.writestr('module.json', json.dumps({
                        'app': {'bundleName': 'com.moviepilot.app', 'versionName': '2.2.0'},
                        'module': {'name': 'tv_entry', 'deviceTypes': devices},
                    }))
                    zf.writestr('ets/modules.abc', b'abc-tv')
                    zf.writestr('libs/arm64-v8a/libmoviepilot_core_ohos.so', b'\x7fELF')

            report = VERIFY.verify_hap(valid_tv_hap, '2.2.0', variant='tv')
            self.assertEqual(report['variant'], 'tv')
            self.assertEqual(report['deviceTypes'], ['tv'])
            with self.assertRaises(ValueError):
                VERIFY.verify_hap(invalid_tv_hap, '2.2.0', variant='tv')
