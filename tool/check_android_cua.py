"""Check a release APK offline or run the installed ARM64 debug probe."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tarfile
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = 'app.rp.preview.flutterdev'


def check_release(apk, aapt):
    manifest = subprocess.check_output(
        [aapt, 'dump', 'xmltree', apk, 'AndroidManifest.xml'], encoding='utf-8')
    for value in ('app.rp.relink.RelinkApplication', 'app.rp.relink.PhoneProvider',
                  'com.relink.app.shizuku', 'moe.shizuku.privileged.api'):
        if f'"{value}"' not in manifest:
            raise RuntimeError(f'Missing phone integration in release manifest: {value}')
    with ZipFile(apk) as package:
        dart = package.read('lib/arm64-v8a/libapp.so')
        if b'phone-control' not in dart or b'relink/phone' not in dart:
            raise RuntimeError('Missing phone control in Flutter release')
        dex = b''.join(package.read(p) for p in package.namelist() if p.endswith('.dex'))
        if b'Lapp/rp/relink/PhoneDriver;' not in dex or b'relink/phone' not in dex:
            raise RuntimeError('Missing phone driver or channel in release')
        if (b'Lapp/rp/relink/PhoneProvider;' not in dex or b'Lapp/rp/relink/PhoneCompatMain;' not in dex
                or b'relink.phone' not in dex or b'compat_start' not in dex):
            raise RuntimeError('Missing Shizuku compatibility startup in release')
        if ('CuaProbe' in manifest or b'Lapp/rp/relink/CuaProbe;' in dex
                or 'assets/cua-probe.mjs' in package.namelist()):
            raise RuntimeError('Debug phone probe present in release')
        missing = {'android-cua.mjs', 'phone-control.mjs'}
        with package.open('assets/dsh/host.archive') as host, tarfile.open(fileobj=host, mode='r|gz') as files:
            for member in files:
                if member.isfile() and member.size:
                    missing.discard(member.name)
                if not missing:
                    break
        if missing:
            raise RuntimeError(f'Missing phone modules in DSH: {sorted(missing)}')
    print('Release phone control present, debug probe absent')


def adb(*args):
    result = subprocess.run(['adb', *args], capture_output=True, text=True,
                            encoding='utf-8', errors='replace', timeout=360)
    if result.returncode:
        raise RuntimeError(result.stderr or result.stdout or f'adb {args[0]} failed')
    return result.stdout.strip()


def installed_hash():
    if 'package:' + PACKAGE not in adb('shell', 'pm', 'list', 'packages', '--user', 'current', PACKAGE).splitlines():
        return None
    for row in adb('shell', 'pm', 'path', '--user', 'current', PACKAGE).splitlines():
        if row.startswith('package:') and row.endswith('/base.apk'):
            return adb('shell', 'sha256sum', row[8:]).split()[0]
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--release-apk', type=Path)
    parser.add_argument('--aapt', default='aapt')
    parser.add_argument('--shizuku', action='store_true', help='Use an already authorized Shizuku service')
    parser.add_argument('--launch-only', metavar='PACKAGE', help='Launch one explicitly selected target and check its window only')
    args = parser.parse_args()
    if args.release_apk:
        if args.shizuku or args.launch_only:
            parser.error('release APK inspection is offline only')
        return check_release(args.release_apk, args.aapt)
    if args.launch_only and (not args.shizuku or not all(s.isascii() and s.isidentifier() for s in args.launch_only.split('.'))):
        parser.error('launch-only requires --shizuku and a package name')
    output = ROOT / 'build/app/outputs/apk/debug'
    meta = json.loads((output / 'output-metadata.json').read_text(encoding='utf-8'))
    if meta['applicationId'] != PACKAGE or len(meta['elements']) != 1:
        raise RuntimeError('Build the ARM64 debug APK first')
    apk = output / meta['elements'][0]['outputFile']
    with apk.open('rb') as source:
        digest = hashlib.file_digest(source, 'sha256').hexdigest()
    if installed_hash() != digest:
        raise RuntimeError('Install the matching ARM64 debug build before running this check')
    # Instrumentation restarts the entire target process, including any open conversation.
    if PACKAGE in adb('shell', 'ps', '-A', '-o', 'NAME').splitlines():
        raise SystemExit('Relink is running. Skipping the virtual display probe to avoid restarting it.')
    mode = ['-e', 'mode', 'launch-only', '-e', 'target', args.launch_only] if args.launch_only else ['-e', 'mode', 'isolated-fixture']
    report = adb('shell', 'am', 'instrument', '-w', *mode,
                 '-e', 'driver', 'shizuku' if args.shizuku else 'instrumentation',
                 PACKAGE + '/app.rp.relink.CuaProbe')
    print(report)
    if ('report=PASS display=' not in report or 'INSTRUMENTATION_CODE: -1' not in report
            or (args.shizuku and 'driver=Shizuku' not in report)
            or (args.launch_only and 'target=' + args.launch_only not in report)):
        raise SystemExit(1)


if __name__ == '__main__':
    main()
