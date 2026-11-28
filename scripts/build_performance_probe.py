#!/usr/bin/env python3
"""Build the supplemental Flow probe from an existing macOS Release source list.

Does not modify repository source files, Xcode settings or app bundle. Keep the supplied
SwiftFileList and source tree stable for provenance. Output is a headless probe,
not a release app, and must never be reported as GUI/production measurements.
"""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--file-list', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    sources = [Path(line.strip().strip('"')) for line in args.file_list.read_text().splitlines() if line.strip()]
    entrypoints = [p for p in sources if p.name == 'ThruFlowApp.swift']
    if len(entrypoints) != 1 or not all(p.is_file() for p in sources):
        parser.error('Require an intact macOS app source list with exactly one ThruFlowApp.swift')
    sources.remove(entrypoints[0])
    probe_source = Path(__file__).with_name('performance_flow_probe.swift')
    hashes = {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in sources + entrypoints + [probe_source]}
    sdk = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
    developer = subprocess.check_output(['xcode-select', '-p'], text=True).strip()
    plugins = Path(developer) / 'Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins'
    command = ['xcrun', 'swiftc', '-O', '-whole-module-optimization', '-parse-as-library',
               '-module-cache-path', str(args.output.resolve().parent / 'ThruFlowProbeModuleCache'),
               '-swift-version', '5', '-default-isolation', 'MainActor',
               '-enable-upcoming-feature', 'MemberImportVisibility',
               '-target', 'arm64-apple-macos14.0', '-sdk', sdk,
               '-module-name', 'ThruFlowPerformanceProbe']
    for name in ('SwiftData', 'SwiftUI', 'Foundation', 'Observation', 'Previews', 'AppIntents', 'Swift'):
        library = plugins / f'lib{name}Macros.dylib'
        if library.exists():
            command += ['-Xfrontend', '-load-plugin-library', '-Xfrontend', str(library)]
    command += [str(p) for p in sources]
    with tempfile.TemporaryDirectory(prefix='thruflow-probe-', dir=args.output.resolve().parent) as temporary:
        # Preserve declarations used by native callers, replacing only @main.
        # The App init/body are compiled but never constructed by this probe.
        app_source = entrypoints[0].read_text()
        if app_source.count('@main\n') != 1:
            parser.error('Expected one standalone @main attribute in app entry point')
        copied_entry = Path(temporary) / 'ThruFlowApp.swift'
        copied_entry.write_text(app_source.replace('@main\n', '', 1))
        command += [str(copied_entry), str(probe_source),
                    '-o', str(args.output)]
        subprocess.run(command, check=True)
    if any(hashlib.sha256(Path(p).read_bytes()).hexdigest() != digest for p, digest in hashes.items()):
        args.output.unlink(missing_ok=True)
        raise RuntimeError('Source changed during probe compilation; binary discarded')
    manifest = dict(kind='supplemental-headless-flow-probe', optimization='-O -whole-module-optimization',
                    keychain_bypass_required=True,
                    target='arm64-apple-macos14.0', source_sha256=hashes,
                    probe_sha256=hashlib.sha256(Path(__file__).with_name('performance_flow_probe.swift').read_bytes()).hexdigest(),
                    swift_version=subprocess.check_output(['xcrun', 'swiftc', '--version'], text=True).strip(),
                    executable_sha256=hashlib.sha256(args.output.read_bytes()).hexdigest(),
                    entrypoint_change='temporary copy removes only @main; app init/body never invoked')
    Path(str(args.output) + '.build.json').write_text(json.dumps(manifest, indent=2) + '\n')


if __name__ == '__main__':
    main()
