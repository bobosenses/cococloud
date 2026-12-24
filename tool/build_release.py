"""Run with Python 3.9+ on a native host. Builds locally without publishing."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT.parent / '.tools'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('target', choices=['android', 'windows', 'macos', 'ios', 'ipa'])
    parser.add_argument('--offline', action='store_true', help='Use cached Pub dependencies')
    args = parser.parse_args()
    target = args.target
    if target in ('ios', 'ipa', 'macos') and sys.platform != 'darwin':
        parser.error('Apple targets require macOS, full Xcode and CocoaPods')
    if target == 'windows' and sys.platform != 'win32':
        parser.error('Windows requires a Windows host with Visual Studio Desktop C++')
    if target == 'android' and not (ROOT / 'android/key.properties').is_file():
        parser.error('Configure android/key.properties for release signing first')
    env = os.environ.copy()
    env.setdefault('PUB_HOSTED_URL', 'https://pub.flutter-io.cn')
    env.setdefault('FLUTTER_STORAGE_BASE_URL', 'https://storage.flutter-io.cn')
    if sys.platform == 'linux' and (TOOLS / 'flutter/bin/flutter').is_file():
        env['PATH'] = str(TOOLS / 'flutter/bin') + os.pathsep + env['PATH']
        for name, path in [('ANDROID_HOME', 'android-sdk'), ('ANDROID_SDK_ROOT', 'android-sdk'),
                           ('XDG_CONFIG_HOME', 'xdg-config'), ('GRADLE_USER_HOME', 'gradle-home')]:
            env.setdefault(name, str(TOOLS / path))
    flutter = shutil.which('flutter', path=env['PATH'])
    if not flutter:
        parser.error('Flutter SDK is missing from PATH')

    def run(*command):
        subprocess.run(command, cwd=ROOT, env=env, check=True)

    run(flutter, 'pub', 'get', *(['--offline'] if args.offline else []))
    run(flutter, 'analyze', '--no-pub')
    run(flutter, 'test', '--no-pub', '-r', 'expanded')
    run(flutter, 'build', 'apk' if target == 'android' else target, '--release', '--no-pub',
        *(['--no-codesign'] if target == 'ios' else []))
    if target == 'windows':
        release = ROOT / 'build/windows/x64/runner/Release'
        for name in ['pan_app.exe', 'flutter_windows.dll', 'data/flutter_assets']:
            if not (release / name).exists():
                raise FileNotFoundError(name)
        print(shutil.make_archive(str(ROOT / 'build/PanApp-windows-x64'), 'zip', release))
    elif target == 'macos':
        run('ditto', '-c', '-k', '--keepParent', 'build/macos/Build/Products/Release/PanApp.app',
            'build/PanApp-macos.zip')


if __name__ == '__main__':
    main()
