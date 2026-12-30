"""Run the offline CUA check in the installed ARM64 debug build."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = 'app.rp.preview.flutterdev'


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
    parser.add_argument('--shizuku', action='store_true', help='Use an already authorized Shizuku service')
    parser.add_argument('--launch-only', metavar='PACKAGE', help='Launch one explicitly selected target and check its window only')
    args = parser.parse_args()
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
