#!/usr/bin/env python3
"""Build and repeat a visible, isolated macOS Flow Start CPU benchmark.

Usage: python3 scripts/run_mac_startup_benchmark.py --output /tmp/startup.json
Repeat using the verified build: add --reuse-build (same --derived-data).
Requires macOS GUI and Accessibility permission for the compiled AX controller.
No Production process is controlled. Release optimization is retained, while
DEBUG enables existing --demo-data in-memory fixture hooks. This is a diagnostic
build, not the App Store executable. Run paired comparisons on the same machine
without competing builds/profilers. 100% CPU means one core; GPU/WindowServer are
excluded. Keep the benchmark window unobscured throughout all repetitions.
"""
import argparse
import bisect
import datetime
import hashlib
import fcntl
import json
import math
import os
from pathlib import Path
import platform
import plistlib
import selectors
import statistics
import subprocess
import sys
import threading
import time

import performance_sample as perf

ROOT = Path(__file__).resolve().parents[1]
BUNDLE_ID = 'com.shigorefu.thruflow.cpucheck'
BUILD_SETTINGS = ['SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG',
                  'SWIFT_OPTIMIZATION_LEVEL=-O', 'ENABLE_CODE_COVERAGE=NO', 'CLANG_ENABLE_CODE_COVERAGE=NO', 'CODE_SIGNING_ALLOWED=NO',
                  'PRODUCT_BUNDLE_IDENTIFIER=' + BUNDLE_ID,
                  'COMPILER_INDEX_STORE_ENABLE=NO']
FIXTURE_FILES = ['ThruFlow/Shared/Application/Persistence/AppModelContainerFactory.swift',
                 'ThruFlow/Shared/Application/Statistics/StatisticsDemoData.swift',
                 'ThruFlow/Platforms/macOS/App/ThruFlowApp.swift']


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def command(args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def source_provenance():
    files = command(['git', 'ls-files', '-co', '--exclude-standard', '--',
                     'ThruFlow', 'ThruFlow.xcodeproj']).splitlines()
    hashes = {name: sha(ROOT / name) for name in sorted(set(files)) if (ROOT / name).is_file()}
    return dict(revision=command(['git', 'rev-parse', 'HEAD']),
                status=command(['git', 'status', '--short']),
                source_sha256=hashlib.sha256(json.dumps(hashes, sort_keys=True).encode()).hexdigest(),
                fixture_sources={name: sha(ROOT / name) for name in FIXTURE_FILES})


def cpu_at(samples, timestamp):
    """Linear interpolation of cumulative CPU; never extrapolate."""
    xs = [s['monotonic_seconds'] for s in samples]
    index = bisect.bisect_right(xs, timestamp) - 1
    if index < 0 or timestamp > xs[-1]:
        raise ValueError('CPU window is outside sampled coverage')
    if index == len(samples) - 1:
        return samples[index]['cpu_seconds']
    a, b = samples[index:index + 2]
    return a['cpu_seconds'] + (b['cpu_seconds'] - a['cpu_seconds']) * (
        timestamp - a['monotonic_seconds']) / (b['monotonic_seconds'] - a['monotonic_seconds'])


def startup_metrics(samples, start):
    if len(samples) < 2:
        raise ValueError('At least two CPU samples are required')
    perf.summarize([dict(s, elapsed_seconds=s['monotonic_seconds'] - samples[0]['monotonic_seconds']) for s in samples])
    def delta(a, b):
        return cpu_at(samples, start + b) - cpu_at(samples, start + a)
    # For piecewise-linear cumulative counters, extrema occur when either edge
    # coincides with a sample knot. Include both sets and window boundaries.
    candidates = {0., 4.}
    for sample in samples:
        t = sample['monotonic_seconds'] - start
        candidates.update(x for x in (t, t - 1) if 0 <= x <= 4)
    peak, offset = max((100 * delta(t, t + 1), t) for t in candidates)
    return dict(first_2s_cpu_seconds=delta(0, 2),
                first_2s_mean_cpu_percent=50 * delta(0, 2),
                startup_0_5s_max_rolling_1s_cpu_percent=peak,
                startup_peak_window_start_seconds=offset,
                mean_5_30s_cpu_percent=4 * delta(5, 30),
                maximum_sample_gap_seconds=max(b['monotonic_seconds'] - a['monotonic_seconds']
                                               for a, b in zip(samples, samples[1:])))


def stop(child):
    if child and child.poll() is None:
        child.terminate()
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait(timeout=5)


def read_event(controller, timeout=30):
    with selectors.DefaultSelector() as selector:
        selector.register(controller.stdout, selectors.EVENT_READ)
        if not selector.select(timeout):
            raise RuntimeError('AX controller response timed out')
        line = controller.stdout.readline()
    if not line:
        raise RuntimeError('AX controller exited; see controller log (Accessibility may be required)')
    return json.loads(line)


def ask(controller, text):
    controller.stdin.write(text + '\n')
    controller.stdin.flush()
    return read_event(controller, timeout=8)


def check_visible(event):
    if not event.get('exposure', {}).get('visible'):
        raise RuntimeError('Diagnostic window must remain active, unlocked and unobscured')


def run_once(executable, helper, output, number, interval, timebase):
    samples, errors, exposures = [], [], []
    finished = threading.Event()
    child = controller = None
    logbase = output.with_suffix(f'.run-{number}')
    with logbase.with_suffix(logbase.suffix + '.app.log').open('w') as app_log, \
         logbase.with_suffix(logbase.suffix + '.ax.log').open('w') as ax_log:
        try:
            environment = dict(os.environ, THRUFLOW_DISABLE_CLOUDKIT='1')
            child = subprocess.Popen([str(executable), '--demo-data', '--local-store', '-AppleLanguages', '(ja)'],
                                     env=environment, stdout=app_log, stderr=app_log)
            # The helper waits for NSRunningApplication registration and AX UI readiness.
            time.sleep(1)
            if child.poll() is not None:
                raise RuntimeError('Diagnostic app exited during launch')
            subprocess.run(['open', str(executable.parents[2])], check=True)
            controller = subprocess.Popen([str(helper), str(child.pid), str(executable)],
                                          stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                          stderr=ax_log, text=True, bufsize=1)
            ready = read_event(controller)
            if ready.get('event') != 'ready':
                raise RuntimeError('Missing AX readiness receipt: ' + json.dumps(ready))
            check_visible(ready)
            if abs(time.monotonic() - ready['uptime']) > 1:
                raise RuntimeError('Python/Swift monotonic clocks do not match')
            actual, initial = perf.read_process(child.pid)
            if Path(actual).resolve() != executable:
                raise RuntimeError('Child executable identity mismatch')
            def sample_loop():
                try:
                    while not finished.is_set():
                        actual, usage = perf.read_process(child.pid)
                        if usage.proc_start_abstime != initial.proc_start_abstime or Path(actual).resolve() != executable:
                            raise RuntimeError('Target process identity changed')
                        samples.append(dict(monotonic_seconds=time.monotonic(),
                                            cpu_seconds=perf.ticks_to_seconds(usage.user_time, usage.system_time, timebase),
                                            user_cpu_ticks=usage.user_time, system_cpu_ticks=usage.system_time,
                                            rss_bytes=usage.resident_size, footprint_bytes=usage.phys_footprint))
                        finished.wait(interval)
                except Exception as error:
                    errors.append(str(error))
            sampler = threading.Thread(target=sample_loop, daemon=True)
            sampler.start()
            try:
                time.sleep(.2)  # Bracket AXPress with cumulative CPU samples.
                press = ask(controller, 'PRESS')
                if press.get('event') != 'press' or press.get('status') != 0:
                    raise RuntimeError('AXPress did not succeed')
                start = press['before']
                while time.monotonic() < start + 30 + interval:
                    check_visible(event := ask(controller, 'STATUS'))
                    exposures.append(event)
                    if errors:
                        raise RuntimeError(errors[0])
                    time.sleep(min(1, max(0, start + 30 + interval - time.monotonic())))
                final = ask(controller, 'FINAL')
                check_visible(final)
                if not final.get('running') or not final.get('stream'):
                    raise RuntimeError('Expected active Flow and stream after Start')
            finally:
                finished.set()
                sampler.join(timeout=3)
            if errors:
                raise RuntimeError(errors[0])
            return dict(number=number, pid=child.pid, process_start_abstime=initial.proc_start_abstime,
                        ready=ready, press=press, final=final, exposure_checks=exposures,
                        metrics=startup_metrics(samples, start), samples=samples)
        finally:
            finished.set()
            stop(controller)
            stop(child)
            if child and child.poll() is None:
                raise RuntimeError('Owned diagnostic app did not stop')


def normalized_build_command(build):
    args = list(build['command'])
    index = args.index('-derivedDataPath')
    del args[index:index + 2]  # Output location is not a compiler setting.
    return args


def validate_report(report, max_age_hours=None, now=None):
    """Recompute receipts rather than trusting successful status or medians."""
    if report.get('schema_version') != 1 or report.get('status') != 'complete' or report.get('error'):
        raise ValueError('Require a complete successful schema-1 startup report')
    now = now or datetime.datetime.now(datetime.timezone.utc)
    recorded = datetime.datetime.strptime(report['recorded_at'], '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=datetime.timezone.utc)
    built = datetime.datetime.strptime(report['build']['built_at'], '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=datetime.timezone.utc)
    if recorded < built:
        raise ValueError('Stale report predates its build')
    if max_age_hours is not None and (now - recorded).total_seconds() > max_age_hours * 3600:
        raise ValueError('Stale report exceeds --max-age-hours')
    build = report['build']
    if build['kind'] != 'isolated-mac-startup-benchmark-v1' or not build['xcode']:
        raise ValueError('Unsupported build provenance')
    for digest in (build['executable_sha256'], build['source']['source_sha256'], *build['source']['fixture_sources'].values()):
        if not isinstance(digest, str) or len(digest) != 64 or any(c not in '0123456789abcdef' for c in digest):
            raise ValueError('Missing or invalid build digest')
    settings = normalized_build_command(build)
    if not all(setting in settings for setting in BUILD_SETTINGS):
        raise ValueError('Stale or unsupported build settings')
    tb = report['mach_timebase']
    if not all(isinstance(tb[k], int) and tb[k] > 0 for k in ('numer', 'denom')):
        raise ValueError('Invalid Mach timebase')
    runs = report['runs']
    if not runs:
        raise ValueError('No successful repetitions')
    geometries = set()
    for number, run in enumerate(runs, 1):
        if run['number'] != number or run['press']['status'] != 0 or not run['final']['running'] or not run['final']['stream']:
            raise ValueError('Invalid Start/Flow receipt')
        before, after = run['press']['before'], run['press']['after']
        if not all(isinstance(t, (int, float)) and math.isfinite(t) for t in (before, after)) or after < before:
            raise ValueError('Invalid AXPress timestamps')
        if not run['exposure_checks']:
            raise ValueError('Missing visibility checks')
        for event in [run['ready'], *run['exposure_checks'], run['final']]:
            exposure = event['exposure']
            if exposure.get('visible') is not True or exposure.get('active') is not True or exposure.get('locked') is not False or exposure.get('uncovered_grid_points') != 120 or exposure.get('grid_points') != 120:
                raise ValueError('Invalid visibility evidence')
            geometry = tuple(exposure[k] for k in ('x', 'y', 'width', 'height'))
            if not all(isinstance(x, (int, float)) and math.isfinite(x) for x in geometry) or geometry[2] < 600 or geometry[3] < 350:
                raise ValueError('Invalid window geometry')
            geometries.add(geometry)
        samples = run['samples']
        for sample in samples:
            user, system = sample['user_cpu_ticks'], sample['system_cpu_ticks']
            if not all(isinstance(x, int) and x >= 0 for x in (user, system)) or not math.isclose(sample['cpu_seconds'], perf.ticks_to_seconds(user, system, tb), rel_tol=1e-9, abs_tol=1e-9):
                raise ValueError('Invalid kernel CPU tick conversion')
        expected = startup_metrics(samples, before)
        if run['metrics'].keys() != expected.keys() or any(not isinstance(run['metrics'][k], (int, float)) or not math.isclose(run['metrics'][k], v, rel_tol=1e-9, abs_tol=1e-9) for k, v in expected.items()):
            raise ValueError('Stale or tampered per-run metrics')
    if len(geometries) != 1:
        raise ValueError('Window geometry changed during repetitions')
    medians = {key: statistics.median(run['metrics'][key] for run in runs) for key in runs[0]['metrics']}
    if report['median_metrics'].keys() != medians.keys() or any(not isinstance(report['median_metrics'][k], (int, float)) or not math.isclose(report['median_metrics'][k], v, rel_tol=1e-9, abs_tol=1e-9) for k, v in medians.items()):
        raise ValueError('Stale or tampered median metrics')
    return next(iter(geometries)), recorded


def compare_reports(baseline, current, margins=None, max_age_hours=None, now=None):
    margins = margins or {}
    old_geometry, old_time = validate_report(baseline, max_age_hours, now)
    new_geometry, new_time = validate_report(current, max_age_hours, now)
    for key in ('scenario', 'configuration', 'fixture', 'machine', 'instrumentation', 'mach_timebase'):
        if baseline[key] != current[key]:
            raise ValueError('Non-equivalent ' + key)
    if old_geometry != new_geometry:
        raise ValueError('Non-equivalent window geometry')
    if len(baseline['runs']) != len(current['runs']):
        raise ValueError('Non-equivalent repetition count')
    if normalized_build_command(baseline['build']) != normalized_build_command(current['build']) or baseline['build']['xcode'] != current['build']['xcode']:
        raise ValueError('Non-equivalent build settings/toolchain')
    if baseline['build']['source']['fixture_sources'] != current['build']['source']['fixture_sources']:
        raise ValueError('Non-equivalent fixture source fingerprints')
    if new_time < old_time:
        raise ValueError('Stale current report predates baseline')
    metrics = current['median_metrics']
    if any(key not in metrics or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0 for key, value in margins.items()):
        raise ValueError('Margins require a known metric and a finite nonnegative absolute delta')
    rows = []
    failures = []
    for key, value in metrics.items():
        old = baseline['median_metrics'][key]
        delta = value - old
        row = dict(metric=key, baseline=old, current=value, delta=delta)
        if key in margins:
            row.update(allowed_delta=margins[key], passed=delta <= margins[key])
            if not row['passed']:
                failures.append(key)
        rows.append(row)
    return dict(comparable=True, aggregation='median of repetitions', metrics=rows,
                budget_status=('failed' if failures else 'passed') if margins else 'not-configured',
                exceeded_metrics=failures)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--compare', type=Path, nargs=2, metavar=('BASE', 'CURRENT'), help='Compare existing successful reports without building or launching')
    parser.add_argument('--margin', action='append', default=[], metavar='METRIC=DELTA', help='Explicit allowed absolute increase in a median metric; repeatable')
    parser.add_argument('--max-age-hours', type=float, help='Optional report age limit for comparison; no implicit expiry')
    parser.add_argument('--derived-data', type=Path, default=ROOT / 'DerivedData/MacStartupBenchmark')
    parser.add_argument('--build-only', action='store_true', help='Build, verify bundle and compile controller, then exit without GUI or Accessibility checks')
    parser.add_argument('--reuse-build', action='store_true', help='Require a matching benchmark build manifest; never adopts an arbitrary app')
    parser.add_argument('--repetitions', type=int, default=3)
    parser.add_argument('--interval', type=float, default=.05)
    args = parser.parse_args()
    if args.compare:
        if args.build_only or args.reuse_build:
            parser.error('--compare cannot be combined with build or launch options')
        try:
            margins = {}
            for entry in args.margin:
                key, value = entry.split('=', 1)
                if key in margins:
                    raise ValueError('Duplicate margin: ' + key)
                margins[key] = float(value)
            if args.max_age_hours is not None and (not math.isfinite(args.max_age_hours) or args.max_age_hours <= 0):
                raise ValueError('--max-age-hours must be finite and positive')
            comparison = compare_reports(*(json.loads(path.read_text()) for path in args.compare), margins=margins, max_age_hours=args.max_age_hours)
            rendered = json.dumps(comparison, indent=2) + '\n'
            if args.output:
                with args.output.open('x') as stream:
                    stream.write(rendered)
            print(rendered, end='')
            return bool(comparison['exceeded_metrics'])
        except (ValueError, KeyError, TypeError, OSError, RuntimeError) as error:
            parser.error(str(error))
    if args.margin or args.max_age_hours is not None:
        parser.error('--margin/--max-age-hours require --compare')
    if args.output is None:
        parser.error('--output is required for a build or benchmark')
    if args.repetitions < 1 or args.repetitions > 20 or not math.isfinite(args.interval) or not .01 <= args.interval <= .1:
        parser.error('Require 1–20 repetitions and 0.01–0.1 second interval')
    if platform.system() != 'Darwin':
        parser.error('Requires physical macOS GUI')
    derived = args.derived_data.expanduser().resolve()
    output = args.output.expanduser().resolve()
    if output.exists():
        parser.error('Output already exists; choose a new report path')
    output.parent.mkdir(parents=True, exist_ok=True)
    derived.mkdir(parents=True, exist_ok=True)
    # A machine-wide lock prevents simultaneous benchmark fixtures. It is
    # released automatically on process exit; no process-name killing is used.
    lock = open('/tmp/thruflow-mac-startup-benchmark.lock', 'a')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        parser.error('Another startup benchmark is already running')
    provenance = source_provenance()
    manifest_path = derived / 'startup-benchmark-build.json'
    app = derived / 'Build/Products/Release/ThruFlow.app'
    executable = (app / 'Contents/MacOS/ThruFlow').resolve()
    build_command = ['xcodebuild', 'build', '-project', 'ThruFlow.xcodeproj', '-scheme', 'ThruFlow',
                     '-configuration', 'Release', '-destination', 'generic/platform=macOS',
                     '-derivedDataPath', str(derived)] + BUILD_SETTINGS
    if args.reuse_build:
        manifest = json.loads(manifest_path.read_text())
        if manifest.get('kind') != 'isolated-mac-startup-benchmark-v1' or manifest.get('command') != build_command:
            parser.error('Build manifest is not from this benchmark configuration')
        if any(manifest.get('source', {}).get(key) != provenance[key] for key in ('revision', 'source_sha256')) or manifest.get('executable_sha256') != sha(executable):
            parser.error('Build manifest does not match current source/executable; rebuild without --reuse-build')
    else:
        print('Building isolated optimized diagnostic app…', flush=True)
        with output.with_suffix('.build.log').open('w') as log:
            subprocess.run(build_command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, check=True)
        if any(source_provenance()[key] != provenance[key] for key in ('revision', 'source_sha256')):
            raise RuntimeError('Source changed during build; rerun from stable source')
        manifest = dict(kind='isolated-mac-startup-benchmark-v1', command=build_command,
                        source=provenance, executable_sha256=sha(executable),
                        xcode=command(['xcodebuild', '-version']),
                        built_at=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()))
        manifest_path.write_text(json.dumps(manifest, indent=2) + '\n')
    with (app / 'Contents/Info.plist').open('rb') as stream:
        if plistlib.load(stream)['CFBundleIdentifier'] != BUNDLE_ID:
            parser.error('Refusing a non-cpucheck app bundle')
    helper = derived / 'startup-benchmark-control'
    helper_source = ROOT / 'scripts/mac_startup_benchmark_control.swift'
    subprocess.run(['xcrun', 'swiftc', '-O', str(helper_source), '-o', str(helper)], cwd=ROOT, check=True)
    if args.build_only:
        print(f'Verified diagnostic build and controller: {manifest_path}')
        return
    subprocess.run([str(helper), '--preflight'], check=True)
    report = dict(schema_version=1, scenario='visible-flow-start-fresh-launch',
                  configuration='Release-with-DEBUG-fixture-hooks', build=manifest,
                  reused_build=args.reuse_build,
                  fixture=dict(kind='StatisticsDemoData/in-memory', areas=3, historical_sessions=21,
                               historical_tasks=21, today_tasks=3, date_basis='launch-local-calendar-day',
                               launch_arguments=['--demo-data', '--local-store', '-AppleLanguages', '(ja)'],
                               live_services='demo no-op notifications/widgets; in-memory connector credentials',
                               defaults='existing isolated demo domain reset by app at each launch'),
                  machine=dict(model=command(['sysctl', '-n', 'hw.model']),
                               cpu=command(['sysctl', '-n', 'machdep.cpu.brand_string']), architecture=platform.machine(),
                               os=platform.platform()),
                  instrumentation=dict(runner_sha256=sha(Path(__file__).resolve()), counter='kernel cumulative user+system Mach ticks via performance_sample.py',
                                       sampler_sha256=sha(ROOT / 'scripts/performance_sample.py'),
                                       controller_sha256=sha(helper_source), interval_seconds=args.interval,
                                       visibility='foreground, unlocked, all 120 grid points unobscured, checked once/second',
                                       interpolation='linear cumulative CPU counters; windows anchored at AXPress before timestamp',
                                       startup_window_seconds=[0, 5], steady_window_seconds=[5, 30]),
                  mach_timebase=perf.mach_timebase(),
                  recorded_at=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), runs=[], status='running')
    def save():
        output.write_text(json.dumps(report, indent=2) + '\n')
    save()
    try:
        for number in range(1, args.repetitions + 1):
            print(f'Run {number}/{args.repetitions}: leave the Flow window unobscured for 30 seconds', flush=True)
            run = run_once(executable, helper, output, number, args.interval, report['mach_timebase'])
            report['runs'].append(run)
            save()
            print(json.dumps(run['metrics']), flush=True)
            if sha(executable) != manifest['executable_sha256']:
                raise RuntimeError('Executable changed during measurement')
        report['status'] = 'complete'
        report['median_metrics'] = {key: statistics.median(run['metrics'][key] for run in report['runs'])
                                    for key in report['runs'][0]['metrics']}
    except BaseException as error:
        report['status'] = 'failed'
        report['error'] = str(error) or type(error).__name__
        raise
    finally:
        save()
    print(f'Report: {output}')


if __name__ == '__main__':
    raise SystemExit(main())
