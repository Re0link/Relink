"""Package Relink's locked DSH Host and Android ARM64 runtime."""

import argparse
from contextlib import contextmanager
import gzip
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import posixpath
import subprocess
import tarfile


ROOT = Path(__file__).resolve().parents[1]
DSH = ROOT / 'dsh'
MODULES = DSH / 'node_modules'
MANIFEST = json.loads((DSH / 'package.json').read_text(encoding='utf8'))
VERSION = MANIFEST['engines']['dsh']
NATIVE_RG = 'librelink_rg.so'
RG_HASH = 'e152ea689d6e8420357e592f0d8253b96476c164118ca3e6e13074fa1705ddda'
PROFILE_DEPS = {
    '@deepseek-ai/dsh-app-boot', '@deepseek-ai/dsh-base', '@deepseek-ai/dsh-cmdline',
    '@deepseek-ai/dsh-home-paths', '@deepseek-ai/dsh-http-proxy',
    '@deepseek-ai/dsh-launch-environment', '@deepseek-ai/dsh-official-bundles',
}
REQUIRED_NATIVE = {
    '@deepseek-ai/node-addon-system-linux-arm64', '@img/sharp-linux-arm64',
    '@img/sharp-libvips-linux-arm64', '@koromix/koffi-linux-arm64',
    'node-addon-require-builtin-linux-arm64-gnu', 'sherpa-onnx-linux-arm64',
}
ANDROID_PATCHES = {
    '@deepseek-ai/dsh-credentials-local': 'ee674912a10b3e263fd2b85648205eab29678881d9533388c98412974e229d44',
    '@deepseek-ai/dsh-util-ripgrep': '58f06ddafed1680885a933bcdb0afa638bf08d5bd9b9689e39cfd82daf7f5822',
    '@deepseek-ai/dsh-tool-bash': 'fd473e46806db2197f1f13429696b0b5ff6c0b2ddc7289c1f353602cab857fa3',
    '@deepseek-ai/dsh-session-persistence-jsonl': 'ad26933988b229bec981ec4789d2fbb70006ebbbdd5b8e642bb8ca94afa1ab65',
    '@deepseek-ai/dsh-attachment-local': '4c5391173deb95d8af1137711374b4a2fa8db6d151cc7cc88d07deba39ec85b6',
}


@contextmanager
def packed_tar(destination):
    temporary = destination.with_suffix('.tmp')
    try:
        with temporary.open('wb') as raw, gzip.GzipFile(filename='', fileobj=raw, mode='wb', compresslevel=4, mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode='w', format=tarfile.GNU_FORMAT, dereference=True) as archive:
                yield archive
        temporary.replace(destination)
    finally:
        temporary.unlink(missing_ok=True)


def reproducible_file(info):
    info.mtime = 0
    info.uid = info.gid = 0
    info.uname = info.gname = ''
    return info


def add_bytes(archive, name, contents):
    item = tarfile.TarInfo(name)
    item.size = len(contents)
    archive.addfile(item, BytesIO(contents))


def replace_once(source, before, after):
    if source.count(before) != 1:
        raise ValueError(f'Unexpected Android patch context: {before}')
    return source.replace(before, after)


def patch_android_package(name, contents, carrier, package_path):
    if hashlib.sha256(contents).hexdigest() != ANDROID_PATCHES[name]:
        raise ValueError(f'Unexpected bundled source for {name} {VERSION}')
    source = contents.decode('utf8')
    if name == '@deepseek-ai/dsh-credentials-local':
        helper = posixpath.relpath('android-credentials.mjs', f'{package_path}/lib')
        source = source.replace('".credentials.yaml"', '".relink-credentials"')
        if source.count('".relink-credentials"') != 2:
            raise ValueError('Unexpected Android credential file name')
        source = replace_once(source, 'this.spec = resolveSpec(config);',
                              'this.spec = resolveSpec(config);\n\t\tthis.vault = new AndroidCredentialFile(writeFileAtomic);')
        # Session edits still use the provider's operation queue. Never watch, lock or reload the sealed file.
        source = replace_once(source, 'await this.loadInitial();',
                              'if (this.vault.sessionOnly) return;\n\t\tawait this.loadInitial();')
        for method in ('loadInitial', 'reconcileFromDisk'):
            signature = f'async {method}() {{'
            source = replace_once(source, signature, signature + '\n\t\tif (this.vault.sessionOnly) return;')
        source = source.replace('await mkdir(dirname(this.spec.filename),',
                                'if (!this.vault.sessionOnly) await mkdir(dirname(this.spec.filename),')
        source = source.replace('withFileLock(this.spec.filename,',
                                'this.vault.lock(withFileLock, this.spec.filename,')
        if source.count('this.vault.lock(') != 4 or source.count('if (!this.vault.sessionOnly) await mkdir') != 3:
            raise ValueError('Unexpected Android credential locking paths')
        source = source.replace('await writeFileAtomic(this.spec.filename,', 'await this.vault.write(this.spec.filename,')
        read = 'await readFile(this.spec.filename, "utf8")'
        source = source.replace(read, 'await this.vault.read(this.spec.filename)')
        if source.count('this.vault.write(') != 4 or source.count('this.vault.read(') != 3:
            raise ValueError('Unexpected Android credential storage paths')
        return (f'import {{ AndroidCredentialFile }} from "{helper}";\n' + source).encode('utf8'), []
    if name == '@deepseek-ai/dsh-util-ripgrep':
        return replace_once(source, 'const dependency = (await import("@vscode/ripgrep")).rgPath;',
                            'const dependency = process.env.RELINK_NATIVE_RG;').encode('utf8'), []
    if name == '@deepseek-ai/dsh-tool-bash':
        source = replace_once(source, 'const bashTool = (jobs) => {', '''const androidPolicy = ctx.get("sandboxPolicy");
	const allowedOnAndroid = agent => agent !== void 0
		&& (androidPolicy?.overrideOf(agent.session) ?? androidPolicy?.defaultMode) === "danger-full-access";
	const masks = new WeakMap();
	ctx.on("agent/pre-step", ({ agent }, next) => {
		const mask = masks.get(agent);
		if (allowedOnAndroid(agent)) {
			if (mask !== void 0) { mask(); masks.delete(agent); }
		} else if (mask === void 0) {
			masks.set(agent, agent.ctx.tools.restrict({ deny: ["bash"] }));
		}
		return next();
	});
	ctx.tools.guard(({ name, agent }) => name === "bash" && !allowedOnAndroid(agent)
		? "Bash requires full access on Android" : void 0);
	const bashTool = (jobs) => {''')
        return source.encode('utf8'), []

    publication = 'android-file-publication.mjs'
    helpers = [publication]
    imports = f'import {{ publishAndroidFile }} from "./{publication}";\n'
    if name == '@deepseek-ai/dsh-session-persistence-jsonl':
        source = replace_once(source, 'await internals.fs.link(staged, currentPath);',
                              'await publishAndroidFile(staged, currentPath);')
        source = replace_once(source, 'await link(tmp, finalPath);', 'await publishAndroidFile(tmp, finalPath);')
    else:
        attachment = 'android-attachment-storage.mjs'
        helpers.append(attachment)
        imports += f'import {{ androidAttachmentBoundary, publishAndroidAlias }} from "./{attachment}";\n'
        source = replace_once(source, 'await ensureDurableDirectory(home, parse(home).root);',
                              'await ensureDurableDirectory(home, androidAttachmentBoundary(home));')
        source = replace_once(source, 'await link(staged.path, target);',
                              'await publishAndroidFile(staged.path, target);')
        source = replace_once(source, 'await unlink(staged.path);',
                              'await unlink(staged.path).catch(error => { if (error.code !== "ENOENT") throw error; });')
        source = replace_once(source, 'await link(source, target);', 'await publishAndroidAlias(source, target);')
    return (imports + source).encode('utf8'), [carrier / helper for helper in helpers]


def matches_platform(manifest):
    for key, value in (('os', 'linux'), ('cpu', 'arm64'), ('libc', 'glibc')):
        constraints = manifest.get(key, [])
        if f'!{value}' in constraints or (any(not entry.startswith('!') for entry in constraints) and value not in constraints):
            return False
    return True


def installed_closure():
    roots = {}
    files = {}
    links = {}
    by_name = {}
    locations = {}
    store = MODULES / '.pnpm'
    hoisted = store / 'node_modules'

    def register(source, expected, optional=False):
        manifest = json.loads((source / 'package.json').read_text(encoding='utf8'))
        name = manifest['name']
        if not matches_platform(manifest):
            if optional:
                return None
            raise ValueError(f'Invalid Android dependency platform: {name}')
        if (name.startswith('@deepseek-ai/libreoffice-kit') or name in {
            '@deepseek-ai/dsh-office-kit', '@deepseek-ai/dsh-tool-document', '@deepseek-ai/dsh-skill-office',
            '@deepseek-ai/dsh-web-app', '@deepseek-ai/dsh-web-frontend', '@deepseek-ai/dsh-desktop',
        }):
            raise ValueError(f'Unexpected dependency in Relink Host: {name}')
        if name != expected or (name.startswith('@deepseek-ai/dsh') and manifest['version'] != VERSION):
            raise ValueError(f'Unexpected package identity at {source}: {name}@{manifest["version"]}')
        source = source.resolve()
        if source in locations:
            return locations[source]
        source.relative_to(store)
        path = f'node_modules/.relink/{len(locations)}/node_modules/{name}'
        locations[source] = path
        files[path] = (source, name)
        by_name.setdefault(name, []).append(path)
        sibling_modules = source.parents[len(name.split('/')) - 1]
        # Match dsh/.pnpmfile.cjs. The SDK preset supplies YAML only.
        deps = () if name == '@deepseek-ai/dsh-sdk-preset' else manifest.get('dependencies', ())
        required = set(deps) | set(manifest.get('peerDependencies', ()))
        optional_names = set(manifest.get('optionalDependencies', ())) | {
            key for key, meta in manifest.get('peerDependenciesMeta', {}).items() if meta.get('optional')
        }
        for dependency in sorted(required | optional_names):
            if name == '@deepseek-ai/dsh' and dependency not in PROFILE_DEPS:
                continue
            if name == '@vscode/ripgrep' and dependency in optional_names:
                continue
            candidates = (sibling_modules / dependency, hoisted / dependency, MODULES / dependency)
            resolved = next((candidate for candidate in candidates if (candidate / 'package.json').is_file()), None)
            if resolved is None:
                if dependency in optional_names:
                    continue
                raise ValueError(f'Install the locked DSH dependencies: {name} -> {dependency}')
            target = register(resolved, dependency, dependency in optional_names)
            if target:
                package_modules = path.removesuffix('/' + name)
                link = f'{package_modules}/{dependency}'
                if link != target:
                    links[link] = target
        return path

    for name in MANIFEST['dependencies']:
        roots[name] = register(MODULES / name, name)
    for name, paths in by_name.items():
        if name not in roots and len(paths) == 1:
            roots[name] = paths[0]
    links.update({f'node_modules/{name}': target for name, target in roots.items()})
    if missing := (REQUIRED_NATIVE | ANDROID_PATCHES.keys()) - by_name.keys():
        raise ValueError(f'Missing Android Host packages: {sorted(missing)}')
    rg = (hoisted / '@vscode/ripgrep-linux-arm64/bin/rg').read_bytes()
    if hashlib.sha256(rg).hexdigest() != RG_HASH:
        raise ValueError('Unexpected bundled ARM64 ripgrep')
    return files, links, rg


def package_files(packed, path, source, name, carrier):
    for directory, dirs, files in os.walk(source):
        local = Path(directory).relative_to(source).as_posix()
        dirs[:] = sorted(entry for entry in dirs if entry not in {'node_modules', '.git'}
                         and not (name.startswith('@deepseek-ai/') and local == '.' and entry == 'src')
                         and not (name == 'node-pty' and local == 'prebuilds' and entry != 'linux-arm64')
                         and not (name == '@koromix/koffi-linux-arm64' and local == '.' and entry == 'musl_arm64')
                         and not (name == '@deepseek-ai/node-addon-system-linux-arm64' and local == 'bin' and entry == 'musl'))
        for file in sorted(files):
            if file.endswith(('.map', '.d.ts', '.d.cts', '.d.mts', '.exe', '.dll', '.pdb', '.lib')):
                continue
            file_path = Path(directory) / file
            relative = file_path.relative_to(source).as_posix()
            member = f'{path}/{relative}'
            if name in ANDROID_PATCHES and relative == 'lib/index.js':
                patched, helpers = patch_android_package(name, file_path.read_bytes(), carrier, path)
                add_bytes(packed, member, patched)
                for helper in helpers:
                    packed.add(helper, arcname=f'{path}/lib/{helper.name}', filter=reproducible_file)
                continue
            item = reproducible_file(packed.gettarinfo(file_path, member))
            if file_path.is_symlink() or not item.isfile():
                raise ValueError(f'Unexpected package link: {member}')
            with file_path.open('rb') as data:
                header = data.read(20)
                if header.startswith(b'\x7fELF'):
                    if header[4:6] != b'\x02\x01' or header[18:20] != b'\xb7\x00':
                        raise ValueError(f'Wrong CPU for Android binary: {member}')
                    item.mode = 0o755
                elif file.endswith(('.node', '.so')):
                    raise ValueError(f'Unexpected native format: {member}')
                data.seek(0)
                packed.addfile(item, data)


def host_archive(destination, carrier, native_dir):
    files, links, rg = installed_closure()
    with packed_tar(destination) as packed:
        for path, (source, name) in sorted(files.items()):
            package_files(packed, path, source, name, carrier)
        for name, target in sorted(links.items()):
            item = tarfile.TarInfo(name)
            item.type, item.mode = tarfile.SYMTYPE, 0o777
            item.linkname = posixpath.relpath(target, posixpath.dirname(name))
            if len(item.linkname.encode('utf8')) > tarfile.LENGTH_LINK:
                raise ValueError(f'Android tar link target too long: {name} -> {item.linkname}')
            packed.addfile(item)
        for file in ('package.json', *MANIFEST['files']):
            if file == 'lib':
                for path in sorted((DSH / file).glob('dsh-headless.mjs*')):
                    packed.add(path, arcname=f'lib/{path.name}', filter=reproducible_file)
                packed.add(DSH / 'lib/THIRD-PARTY-LICENSES.txt', arcname='lib/THIRD-PARTY-LICENSES.txt', filter=reproducible_file)
            else:
                packed.add(DSH / file, arcname=file, filter=reproducible_file)
        packed.add(carrier / 'glibc-node-bootstrap.cjs', arcname='android-node-bootstrap.cjs', filter=reproducible_file)
    (native_dir / NATIVE_RG).write_bytes(rg)
    return len(files)


def unpacked_bytes(path):
    # Match runtime-archive.cpp's allocation accounting, including empty files.
    total = 0
    with tarfile.open(path, 'r:gz') as archive:
        for item in archive:
            if item.isdir() or item.issym():
                total += 4096
            elif item.isfile() and not item.issparse():
                total += (item.size + 4095) // 4096 * 4096
            else:
                raise ValueError(f'Unsupported entry in {path.name}: {item.name}')
    return total


def finalize_runtime(assets, jni):
    binary = (jni / 'librelink_archive.so').read_bytes()
    if (not binary.startswith(b'\x7fELF\x02\x01') or binary[18:20] != b'\xb7\x00'
            or b'Java_app_rp_relink_RuntimeArchiveExtractor_unpack\0' not in binary):
        raise ValueError('Expected the ARM64 runtime extractor')

    fingerprints = []
    properties = []
    for name in ('git', 'host', 'node', 'rootfs'):
        path = assets / f'{name}.archive'
        digest = hashlib.sha256()
        with path.open('rb') as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b''):
                digest.update(block)
        fingerprints.append(digest.hexdigest())
        properties.extend((f'{name}.bytes={path.stat().st_size}',
                           f'{name}.sha256={digest.hexdigest()}',
                           f'{name}.unpackedBytes={unpacked_bytes(path)}'))
    revision = hashlib.sha256(''.join(fingerprints).encode()).hexdigest()[:20]
    (assets / 'archives.properties').write_text('\n'.join(properties) + '\n', encoding='ascii')
    (assets / 'revision').write_text(revision, encoding='ascii')
    return revision


def cloud_archive():
    out = ROOT / 'build/android-runtime/package/assets/cloud'
    out.mkdir(parents=True, exist_ok=True)
    names = ['package.json', 'pnpm-workspace.yaml', 'pnpm-lock.yaml', '.pnpmfile.cjs',
             'cloud-host.mjs', 'cloud-install.sh', *MANIFEST['files']]
    names.remove('lib')
    names.extend(['lib/dsh-headless.mjs', 'lib/THIRD-PARTY-LICENSES.txt'])
    names.extend(path.relative_to(DSH).as_posix() for path in (DSH / 'patches').glob('*.patch'))
    with packed_tar(out / 'host.tgz') as packed:
        for name in sorted(names):
            add_bytes(packed, name, (DSH / name).read_bytes().replace(b'\r\n', b'\n'))
    with (out / 'host.tgz').open('rb') as stream:
        digest = hashlib.file_digest(stream, 'sha256').hexdigest()
    (out / 'revision').write_text(digest, encoding='ascii')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    subprocess.run(['node', ROOT / 'tool/space_api/generate.mjs'], check=True)
    from android_runtime.download import SOURCE, download
    from android_runtime.native import build_native
    from android_runtime.archives import prepare_archives

    out = ROOT / 'build/android-runtime/package'
    assets = out / 'assets/dsh'
    jni = out / 'jni/arm64-v8a'
    assets.mkdir(parents=True, exist_ok=True)
    jni.mkdir(parents=True, exist_ok=True)
    download()
    (assets / 'revision').unlink(missing_ok=True)
    build_native(jni, assets / 'licenses')
    (assets / 'licenses/NOTICE.txt').write_bytes((SOURCE / 'NOTICE.txt').read_bytes())
    prepare_archives(assets)
    packages = host_archive(assets / 'host.archive', SOURCE, jni)
    cloud_archive()
    revision = finalize_runtime(assets, jni)
    with_files = list(assets.glob('*.archive'))
    print(f'DSH {VERSION} runtime {revision}: {packages} packages, '
          f'{(assets / "host.archive").stat().st_size / 1e6:.1f} MB Host, '
          f'{sum(file.stat().st_size for file in with_files) / 1e6:.1f} MB total')


if __name__ == '__main__':
    main()
