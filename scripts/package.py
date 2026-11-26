#!/usr/bin/env python3
"""Build the Band release artifact for this platform.

macOS: dist/Band-<version>-macos-<arch>.zip holding Band.app with Qt deployed
and ad-hoc signed (not notarized). Linux: dist/band-<version>-linux-<arch>.tar.gz
using the system Qt 6.8+. Neither needs Python at run time.
"""
import argparse
import json
import os
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / '.local/build/release'
APPKIT_BUILD = ROOT / '.local/build/appkit-release'
DIST = ROOT / 'dist'
APP_ID = 'io.github.eelcoh.Band'
APPKIT_NAME = 'Band Preview'
AGENTS = ('band-codex', 'band-claude', 'band-copilot', 'band-pi', 'band-agent-hook')
LAUNCHER = '''#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$(readlink -f -- "$0")")/.." && pwd)
case "${1-}" in
    "") exec "$root/bin/band-session" open --payload "$root" --viewer "$root/libexec/band-ui" ;;
    --desktop) exec "$root/bin/band-session" open --payload "$root" --viewer "$root/libexec/band-ui" --desktop ;;
    --install-desktop-entry) shift; exec "$root/bin/band-session" desktop-entry install "$@" ;;
    --remove-desktop-entry) exec "$root/bin/band-session" desktop-entry remove ;;
    *) echo "usage: band [--install-desktop-entry [--container NAME] | --remove-desktop-entry]" >&2; exit 2 ;;
esac
'''


def version():
    # A plain match rather than tomllib, which needs Python 3.11 (macOS ships 3.9).
    match = re.search(r'^\[workspace\.package\][^\[]*?^version = "([^"]+)"', (ROOT / 'Cargo.toml').read_text(), re.M | re.S)
    if not match:
        raise ValueError('Cargo.toml has no [workspace.package] version')
    return match.group(1)


def architecture():
    machine = platform.machine().lower()
    return {'amd64': 'x86_64', 'aarch64': 'arm64'}.get(machine, machine)


def release_archive(*, appkit=False):
    if sys.platform == 'darwin':
        name = 'Band-Preview' if appkit else 'Band'
        return DIST / f'{name}-{version()}-macos-{architecture()}.zip'
    return DIST / f'band-{version()}-linux-{architecture()}.tar.gz'


def build_info(*, qt_bundled):
    revision = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()
    dirty = bool(subprocess.run(['git', 'status', '--porcelain'], cwd=ROOT, capture_output=True, text=True, check=True).stdout)
    return dict(format=1, version=version(), source=revision, source_dirty=dirty, platform=sys.platform,
                architecture=architecture(), qt_bundled=qt_bundled)


def payload_files(payload, runtime, *, qt_bundled):
    """Runtime, agent launchers, integrations, notices and build identity."""
    binaries = payload / 'bin'
    binaries.mkdir(parents=True)
    shutil.copy2(runtime, binaries / 'band-session')
    # The runtime acts as each launcher, selected by the name it is invoked through.
    for name in AGENTS:
        (binaries / name).symlink_to('band-session')
    # Agent hooks find integrations beside bin/ (BAND_AGENT_BIN/../integrations).
    for name in ('pi', 'copilot'):
        shutil.copytree(ROOT / '.local/integrations' / name, payload / 'integrations' / name)
    notices = payload / 'notices'
    notices.mkdir()
    shutil.copy2(ROOT / 'LICENSE', notices / 'LICENSE')
    shutil.copy2(ROOT / 'crates/runtime/native/LICENSE.libghostty-vt', notices / 'LICENSE.libghostty-vt')
    shutil.copy2(ROOT / 'spikes/qt-input/apps-catalog.md', notices / 'app-catalog.md')
    for name in ('fonts', 'themes'):
        for path in (ROOT / name).rglob('*'):
            if path.is_file() and path.name in ('LICENSE', 'OFL.txt', 'README.md'):
                destination = notices / path.relative_to(ROOT)
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(path, destination)
    (payload / 'build-info.json').write_text(json.dumps(build_info(qt_bundled=qt_bundled), indent=2) + '\n')


def assemble_linux(parent, runtime, viewer):
    root = parent / f'band-{version()}-linux-{architecture()}'
    root.mkdir(parents=True)
    payload_files(root, runtime, qt_bundled=False)
    (root / 'libexec').mkdir()
    shutil.copy2(viewer, root / 'libexec/band-ui')
    (root / 'bin/band').write_text(LAUNCHER)
    (root / 'bin/band').chmod(0o755)
    shutil.copy2(ROOT / 'docs/packaging.md', root / 'README.md')
    # The app-menu entry names this file as its icon.
    (root / 'share/icons').mkdir(parents=True)
    shutil.copy2(ROOT / 'native/linux/band.svg', root / 'share/icons/band.svg')
    return root


def assemble_macos(parent, runtime, viewer, launcher, *, deploy=None, sign=True):
    app = viewer.parents[2]
    if app.suffix != '.app' or viewer.name != 'band-ui':
        raise ValueError('Expected the band-ui macOS application bundle')
    bundle = parent / 'Band.app'
    shutil.copytree(app, bundle, symlinks=True)
    payload = bundle / 'Contents/Resources/band'
    payload_files(payload, runtime, qt_bundled=deploy is not None)
    shutil.copy2(launcher, bundle / 'Contents/MacOS/Band')
    shutil.copy2(ROOT / 'native/macos/Band.icns', bundle / 'Contents/Resources/Band.icns')
    info = bundle / 'Contents/Info.plist'
    values = plistlib.loads(info.read_bytes()) if info.exists() else {}
    values.update(CFBundleExecutable='Band', CFBundleIdentifier=APP_ID, CFBundleName='Band',
                  CFBundleDisplayName='Band', CFBundlePackageType='APPL', CFBundleVersion=version(),
                  CFBundleShortVersionString=version(), NSHighResolutionCapable=True,
                  CFBundleIconFile='Band')
    # CMake may generate a read-only plist; publish a new file instead.
    info.unlink(missing_ok=True)
    info.write_bytes(plistlib.dumps(values))
    if deploy is not None:
        deploy(bundle, payload)
    if sign:
        subprocess.run(['/usr/bin/codesign', '--force', '--deep', '--sign', '-', str(bundle)], check=True)
    return bundle


def check_macos_bundle(bundle):
    """Load the controls, dialogs and real client from the signed bundle alone."""
    # The bundle ships only the cocoa platform plugin; offscreen would have to
    # come from the build machine's Qt, which this check exists to rule out.
    environment = {key: value for key, value in os.environ.items()
                   if not key.startswith(('QML_', 'QML2_', 'QT_PLUGIN', 'QT_QPA_', 'DYLD_'))}
    with tempfile.TemporaryDirectory(prefix='band-bundle-check-') as scratch:
        environment.update(QT_QUICK_BACKEND='software', TMPDIR=scratch)
        result = subprocess.run([str(bundle / 'Contents/MacOS/band-ui'), '--check-deployment',
                                 str(bundle / 'Contents/Resources/qml')],
                                env=environment, capture_output=True, text=True, timeout=60)
    try:
        report = json.loads(result.stdout)
    except ValueError:
        raise ValueError(f'Bundle check gave no report: {result.returncode} {result.stderr}') from None
    if result.returncode != 0 or not report.get('qml_ok') or not report.get('client_ok'):
        raise ValueError(f'Bundle does not load from its own Qt: {report} {result.stderr}')
    root = str(bundle.resolve()) + '/'
    outside = [image for image in report.get('loaded_images', [])
               if not image.startswith((root, '/System/', '/usr/lib/'))]
    if outside:
        raise ValueError(f'Bundle loaded Qt from outside itself: {outside}')


def assemble_appkit(parent, runtime, viewer):
    bundle = parent / f'{APPKIT_NAME}.app'
    contents = bundle / 'Contents'
    macos = contents / 'MacOS'
    resources = contents / 'Resources'
    macos.mkdir(parents=True)
    payload_files(resources / 'band', runtime, qt_bundled=False)
    shutil.copy2(viewer, macos / 'band-mac')
    shutil.copy2(ROOT / 'native/macos/Band.icns', resources / 'Band.icns')
    for font in ('jetbrains-mono/JetBrainsMono-Regular.ttf', 'fira-code/FiraCode-Regular.ttf'):
        shutil.copy2(ROOT / 'fonts' / font, resources)
    (contents / 'Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleExecutable='band-mac', CFBundleIdentifier='io.github.eelcoh.band.appkit-preview',
        CFBundleName=APPKIT_NAME, CFBundleDisplayName=APPKIT_NAME, CFBundlePackageType='APPL',
        CFBundleVersion=version(), CFBundleShortVersionString=version(),
        CFBundleIconFile='Band.icns', NSHighResolutionCapable=True,
        NSLocalNetworkUsageDescription='Band connects to your Linux hosts over SSH to display and manage your terminal sessions.')))
    subprocess.run(['/usr/bin/codesign', '--force', '--deep', '--sign', '-', str(bundle)], check=True)
    subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(bundle)], check=True)
    subprocess.run([str(macos / 'band-mac'), '--service-test'], check=True, timeout=60)
    return bundle


def archive_linux(root, destination):
    with tarfile.open(destination, 'w:gz') as archive:
        archive.add(root, arcname=root.name)


def archive_macos(bundle, destination):
    subprocess.run(['/usr/bin/ditto', '-c', '-k', '--keepParent', str(bundle), str(destination)], check=True)


def build(*, appkit=False):
    subprocess.run([sys.executable, str(ROOT / 'scripts/build-runtime.py'), '--release'], check=True)
    if appkit:
        subprocess.run(['cmake', '-S', str(ROOT / 'native/macos/client'), '-B', str(APPKIT_BUILD),
                        '-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release'], check=True)
        subprocess.run(['cmake', '--build', str(APPKIT_BUILD), '--parallel'], check=True)
        return
    subprocess.run(['cmake', '-S', str(ROOT / 'spikes/qt-input'), '-B', str(BUILD),
                    '-DCMAKE_BUILD_TYPE=Release', '-DBAND_TERMINAL_PROBE=ON'], check=True)
    targets = ['band-ui', *(['band-launcher'] if sys.platform == 'darwin' else [])]
    subprocess.run(['cmake', '--build', str(BUILD), '--parallel', '--target', *targets], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--no-build', action='store_true', help='Package the existing release build')
    parser.add_argument('--appkit', action='store_true', help='Package the native macOS preview')
    args = parser.parse_args()
    if sys.platform != 'darwin' and not sys.platform.startswith('linux'):
        parser.error('Packaging supports macOS and Linux')
    if args.appkit and sys.platform != 'darwin':
        parser.error('--appkit requires macOS')
    if not args.no_build:
        build(appkit=args.appkit)
    runtime = ROOT / 'target/release/band-session'
    DIST.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='package-', dir=DIST) as directory:
        parent = Path(directory)
        destination = release_archive(appkit=args.appkit)
        if args.appkit:
            bundle = assemble_appkit(parent, runtime, APPKIT_BUILD / 'band-mac')
            destination.unlink(missing_ok=True)
            archive_macos(bundle, destination)
        elif sys.platform == 'darwin':
            sys.path.insert(0, str(ROOT / 'scripts'))
            from platform_launchers.macos_deploy import toolchain, deploy
            info = toolchain(BUILD / 'workbench-qt-tools.txt')
            # Copy only the QML modules Qt's scanner finds in our sources, not every
            # installed module; the frameworks they need are then deployed as usual.
            imports = Path((BUILD / 'workbench-qml-deploy.txt').read_text().strip())
            bundle = assemble_macos(parent, runtime, BUILD / 'band-ui.app/Contents/MacOS/band-ui', BUILD / 'band-launcher',
                                    deploy=lambda bundle, payload: deploy(bundle, payload, info, ROOT / 'native/macos/qt-deployment',
                                                                          qml_deploy_script=imports))
            check_macos_bundle(bundle)
            destination.unlink(missing_ok=True)
            archive_macos(bundle, destination)
        else:
            root = assemble_linux(parent, runtime, BUILD / 'band-ui')
            archive_linux(root, destination)
    print(f'Release artifact: {destination}')


if __name__ == '__main__':
    main()
