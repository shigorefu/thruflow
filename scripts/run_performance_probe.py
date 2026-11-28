#!/usr/bin/env python3
"""Launch only the isolated supplemental probe, sample its exact child PID.

Pass a binary produced by build_performance_probe.py, never the app executable.
The child must print its READY marker before sampling. All child logs and the
scenario receipt accompany the raw samples. No global process lookup or kill.
"""
import argparse
import json
from pathlib import Path
import selectors
import subprocess
import sys
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--executable', type=Path, required=True)
    parser.add_argument('--scenario', choices=['idle-sync', 'active-sync', 'active-hidden'], required=True)
    parser.add_argument('--revision', required=True)
    parser.add_argument('--machine', required=True)
    parser.add_argument('--seconds', type=float, default=30)
    parser.add_argument('--warmup', type=float, default=5)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    duration = args.seconds + args.warmup + 5
    if args.seconds <= 0 or args.warmup < 0 or duration > 180:
        parser.error('Require seconds > 0, warmup >= 0, seconds + warmup + 5 <= 180')
    # A build manifest is required to prevent accidental launch of the GUI app.
    manifest_path = Path(str(args.executable) + '.build.json')
    manifest = json.loads(manifest_path.read_text())
    if manifest.get('kind') != 'supplemental-headless-flow-probe' or not manifest.get('keychain_bypass_required'):
        parser.error('Executable is not a built supplemental probe')
    import hashlib
    if hashlib.sha256(args.executable.read_bytes()).hexdigest() != manifest['executable_sha256']:
        parser.error('Probe executable does not match build manifest')
    logs = args.output.with_suffix('.log')
    stdout_log = args.output.with_suffix('.stdout.log')
    with logs.open('w') as stderr, stdout_log.open('w') as stdout:
        child = subprocess.Popen([str(args.executable.resolve()), args.scenario, str(duration), '--uitesting'],
                                 stdout=stdout, stderr=subprocess.PIPE, bufsize=0)
        ready = False
        try:
            with selectors.DefaultSelector() as selector:
                selector.register(child.stderr, selectors.EVENT_READ)
                deadline = time.monotonic() + 20
                while time.monotonic() < deadline:
                    if not selector.select(timeout=1):
                        if child.poll() is not None:
                            break
                        continue
                    line = child.stderr.readline().decode(errors='replace')
                    stderr.write(line)
                    stderr.flush()
                    if line.startswith(f'READY pid={child.pid} scenario={args.scenario}'):
                        ready = True
                        break
                    if not line and child.poll() is not None:
                        break
            if not ready:
                raise RuntimeError(f'Probe failed readiness check; see {logs}')
            subprocess.run([sys.executable, str(Path(__file__).with_name('performance_sample.py')),
                            'sample', '--pid', str(child.pid), '--executable', str(args.executable),
                            '--scenario', args.scenario, '--fixture', 'one-area-in-memory',
                            '--settings', 'headless-defaults/no-op-notifications-and-widgets',
                            '--machine', args.machine, '--revision', args.revision,
                            '--instrumentation', 'supplemental-O-source-probe-v2',
                            '--configuration', 'OptimizedProbe',
                            '--seconds', str(args.seconds), '--warmup', str(args.warmup),
                            '--output', str(args.output)], check=True)
            _, remaining = child.communicate(timeout=10)
            stderr.write(remaining.decode(errors='replace'))
            if child.returncode:
                raise RuntimeError(f'Probe exited {child.returncode}')
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
    receipt = json.loads(stdout_log.read_text().strip().splitlines()[-1])
    args.output.with_suffix('.receipt.json').write_text(json.dumps(receipt, indent=2) + '\n')


if __name__ == '__main__':
    main()
