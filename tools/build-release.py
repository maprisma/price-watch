#!/usr/bin/env python3
"""Build a Maprisma Price Watch release: dist/maprisma-price-watch-<version>-x86_64.tar.gz and its SHA-256
(after Maprisma Playground's tools/build-release.py).

The generated catalogs checked against their sources (tools/gen-translations), the Flutter app, the core
CLI and the bar icons (COSMIC applet, KDE/Hyprland tray) built from a clean copy (release mode), the
release identity checked, and one folder maprisma-price-watch-<version>/ with:
    app/                      the bundle (maprisma-price-watch, lib/, data/ with the manual PDFs in
                              flutter_assets, bin/ with maprisma-price-watch-core, -applet and -tray,
                              share/maprisma-price-watch/LICENSE)
    share/applications/       com.maprisma.PriceWatch.desktop, the COSMIC applet's entry
    share/icons/hicolor/scalable/apps/   the app icon and the bar's symbolic icons
    share/icons/hicolor/symbolic/apps/   the app's symbolic icon
    share/autostart/          io.github.ubruckhaus.CosmicMaprismaPriceWatch.Tray.desktop (the tray,
                              KDE Plasma and Hyprland)
    share/systemd/user/       maprisma-price-watch.service and .timer, as templates: nothing installs
                              them by itself (tools/install-local does, with ExecStart set to the
                              installed core); Settings › Background checks needs them
    LICENSE
The AppImage is made from it (packaging/build-appimage.py).

    tools/build-release.py
"""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_ID = 'com.maprisma.PriceWatch'
APPLET_ID = 'io.github.ubruckhaus.CosmicMaprismaPriceWatch'
BINARY = 'maprisma-price-watch'
SKIP = shutil.ignore_patterns('build', '.dart_tool', 'ephemeral', '.flutter-plugins*', 'target')


def version() -> str:
    found = re.search(r'^version: ([0-9]+\.[0-9]+\.[0-9]+)', (ROOT / 'flutter_app/pubspec.yaml').read_text(), re.M)
    if not found:
        sys.exit('no version in flutter_app/pubspec.yaml')
    return found.group(1)


def check_generated():
    """The generated catalogs are committed: building them again must change nothing."""
    subprocess.run([sys.executable, str(ROOT / 'tools/gen-translations')], check=True, stdout=subprocess.DEVNULL)
    changed = subprocess.run(['git', 'status', '--porcelain', '--', 'packages'], cwd=ROOT,
                             capture_output=True, text=True, check=True).stdout.strip()
    if changed:
        sys.exit(f'generated files were out of date (commit them first):\n{changed}')


def check_identity(stage: Path):
    cmake = (stage / 'linux/CMakeLists.txt').read_text()
    if f'set(APPLICATION_ID "{APP_ID}")' not in cmake or f'set(BINARY_NAME "{BINARY}")' not in cmake:
        sys.exit('Unexpected application id or binary name in linux/CMakeLists.txt')


def put(source: Path, target: Path):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, target)


def main():
    ver = version()
    check_generated()
    dist = ROOT / 'dist'
    dist.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='release-', dir=dist) as temp:
        stage = Path(temp) / 'flutter_app'
        shutil.copytree(ROOT / 'flutter_app', stage, ignore=SKIP)
        shutil.copytree(ROOT / 'packages', stage.parent / 'packages', ignore=SKIP)
        shutil.copytree(ROOT / 'bar', stage.parent / 'bar', ignore=SKIP)
        shutil.copytree(ROOT / 'translations', stage.parent / 'translations')  # the bar includes them
        check_identity(stage)
        manuals = sorted((stage / 'assets/manual').glob('*.pdf'))
        if len(manuals) != 8:
            sys.exit(f'expected the 8 manual PDFs in flutter_app/assets/manual, found {len(manuals)}')
        command = ['flutter', '--suppress-analytics', '--no-version-check']
        subprocess.run([*command, 'pub', 'get', '--offline'], cwd=stage, check=True)
        subprocess.run([*command, 'build', 'linux', '--release', '--no-pub', '--no-tree-shake-icons'],
                       cwd=stage, check=True)
        bundle = stage / 'build/linux/x64/release/bundle'
        if not (bundle / BINARY).is_file():
            sys.exit(f'no {BINARY} in the bundle')
        for pdf in manuals:
            if not (bundle / 'data/flutter_assets/assets/manual' / pdf.name).is_file():
                sys.exit(f'{pdf.name} is not in the bundle')
        (bundle / 'bin').mkdir(exist_ok=True)
        core = stage.parent / 'packages/maprisma_price_watch_core'
        subprocess.run(['dart', 'pub', 'get', '--offline'], cwd=core, check=True)
        subprocess.run(['dart', 'compile', 'exe', 'bin/maprisma_price_watch_core.dart',
                        '-o', str(bundle / 'bin/maprisma-price-watch-core')], cwd=core, check=True)
        put(ROOT / 'LICENSE', bundle / 'share/maprisma-price-watch/LICENSE')
        # The checkout's target folder as cache; only the copy's sources are built.
        env = {**os.environ, 'CARGO_TARGET_DIR': str(ROOT / 'bar/target')}
        subprocess.run(['cargo', 'build', '--release', '--locked', '--offline'],
                       cwd=stage.parent / 'bar', env=env, check=True)
        for part in ('applet', 'tray'):
            shutil.copy2(ROOT / f'bar/target/release/{BINARY}-{part}', bundle / 'bin')
        top = Path(temp) / f'{BINARY}-{ver}'
        shutil.copytree(bundle, top / 'app', symlinks=True)
        share = top / 'share'
        pack = ROOT / 'packaging'
        put(pack / f'{APP_ID}.desktop', share / f'applications/{APP_ID}.desktop')
        put(pack / f'bar/{APPLET_ID}.desktop', share / f'applications/{APPLET_ID}.desktop')
        put(pack / f'bar/{APPLET_ID}.Tray.desktop', share / f'autostart/{APPLET_ID}.Tray.desktop')
        put(pack / f'{APP_ID}.svg', share / f'icons/hicolor/scalable/apps/{APP_ID}.svg')
        put(pack / f'{APP_ID}-symbolic.svg', share / f'icons/hicolor/symbolic/apps/{APP_ID}-symbolic.svg')
        for icon in sorted((pack / 'bar').glob('*.svg')):
            put(icon, share / f'icons/hicolor/scalable/apps/{icon.name}')
        for unit in ('maprisma-price-watch.service', 'maprisma-price-watch.timer'):
            put(pack / f'systemd/{unit}', share / f'systemd/user/{unit}')
        shutil.copy2(ROOT / 'LICENSE', top / 'LICENSE')
        archive = dist / f'{BINARY}-{ver}-x86_64.tar.gz'

        def owned(info):          # root-owned in any package made from it, no build user's names
            info.uid = info.gid = 0
            info.uname = info.gname = 'root'
            return info
        with tarfile.open(archive, 'w:gz') as tar:
            tar.add(top, arcname=top.name, filter=owned)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    (dist / f'{archive.name}.sha256').write_text(f'{digest}  {archive.name}\n')
    print(f'\n{archive}\nsha256 {digest}')


if __name__ == '__main__':
    main()
