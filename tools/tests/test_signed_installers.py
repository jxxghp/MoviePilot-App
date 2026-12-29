"""覆盖本地签名打包的设备范围和 Apple 描述文件选择。"""

from datetime import datetime
from hashlib import sha1
import io
import json
from pathlib import Path
import runpy
import unittest
import zipfile


TOOLS = Path(__file__).resolve().parents[1]
PACKAGER = runpy.run_path(str(TOOLS / 'build-signed-installers.py'))
HELPER = PACKAGER['load_helper'](TOOLS / 'harmony/build-appgallery.py')


class SignedInstallerTests(unittest.TestCase):
    """检查两种鸿蒙产物，以及 Apple 证书与不同设备描述文件的匹配。"""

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
