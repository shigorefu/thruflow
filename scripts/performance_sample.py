#!/usr/bin/env python3
"""Read-only macOS process sampler. Never launches or modifies an app/store.

CPU is a delta of kernel cumulative user+system Mach ticks, converted using
mach_timebase_info, not ps's decaying %CPU. These counters are not nanoseconds
on Apple Silicon (the measured M4 timebase is 125/3 ns per tick).
100% means one CPU core. RSS and footprint are bytes; peaks are sampled peaks.
Scenario/state, fixture and build provenance must be supplied by the operator.
performance_budget.example.json is illustrative, not a calibrated/approved gate.
Physical GUI measurements additionally require an independently verified visible
scene, window size, power/thermal state, fixture and absence of competing work.
This sampler cannot establish any of those conditions or prove UI parity.
"""
import argparse
import ctypes
import hashlib
import json
import math
from pathlib import Path
import platform
import statistics
import time


class RUsage(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [
        (name, ctypes.c_uint64) for name in (
            "user_time", "system_time", "pkg_idle_wkups", "interrupt_wkups",
            "pageins", "wired_size", "resident_size", "phys_footprint",
            "proc_start_abstime", "proc_exit_abstime")]


class MachTimebase(ctypes.Structure):
    _fields_ = [('numer', ctypes.c_uint32), ('denom', ctypes.c_uint32)]


def mach_timebase():
    value = MachTimebase()
    status = ctypes.CDLL('/usr/lib/libSystem.B.dylib').mach_timebase_info(ctypes.byref(value))
    if status or not value.numer or not value.denom:
        raise RuntimeError('Cannot determine Mach CPU counter timebase')
    return dict(numer=value.numer, denom=value.denom)


def ticks_to_seconds(user_ticks, system_ticks, timebase):
    return (user_ticks + system_ticks) * timebase['numer'] / timebase['denom'] / 1e9


def read_process(pid):
    lib = ctypes.CDLL('/usr/lib/libproc.dylib', use_errno=True)
    path = ctypes.create_string_buffer(4096)
    if lib.proc_pidpath(pid, path, len(path)) <= 0:
        raise OSError(ctypes.get_errno(), 'Cannot identify exact process executable')
    usage = RUsage()
    if lib.proc_pid_rusage(pid, 0, ctypes.byref(usage)) != 0:
        raise OSError(ctypes.get_errno(), 'Cannot read process resource usage')
    return path.value.decode(), usage


def summarize(samples):
    if len(samples) < 2:
        raise ValueError('At least two samples are required')
    for sample in samples:
        for field in ('elapsed_seconds', 'cpu_seconds', 'rss_bytes', 'footprint_bytes'):
            value = sample[field]
            if not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
                raise ValueError(f'Invalid sample field {field}')
    intervals = []
    for previous, current in zip(samples, samples[1:]):
        wall = current['elapsed_seconds'] - previous['elapsed_seconds']
        cpu = current['cpu_seconds'] - previous['cpu_seconds']
        if wall <= 0 or cpu < 0:
            raise ValueError('Non-monotonic sample sequence')
        intervals.append(cpu / wall * 100)
    duration = samples[-1]['elapsed_seconds'] - samples[0]['elapsed_seconds']
    cpu = samples[-1]['cpu_seconds'] - samples[0]['cpu_seconds']
    return dict(duration_seconds=duration, cpu_seconds=cpu,
                mean_cpu_percent=100 * cpu / duration,
                peak_sampled_cpu_percent=max(intervals),
                mean_rss_bytes=statistics.mean(s['rss_bytes'] for s in samples),
                peak_sampled_rss_bytes=max(s['rss_bytes'] for s in samples),
                peak_sampled_footprint_bytes=max(s['footprint_bytes'] for s in samples))


def compare(baseline, candidate, budgets):
    """Fail closed on unmatched scenarios; budgets are explicit absolute deltas.

    No universal CPU/RSS thresholds are invented. Calibrate approved deltas on
    repeated runs on the same physical device, then version the budget JSON.
    """
    failures = []
    for label, report in (('baseline', baseline), ('candidate', candidate)):
        if report.get('schema_version') != 2 or report.get('cpu_counter_units') != 'mach_absolute_ticks':
            failures.append(f'Invalid {label} CPU unit protocol (require schema 2 Mach ticks)')
        for key in ('revision', 'executable_sha256', 'samples', 'metrics'):
            if not report.get(key):
                failures.append(f'Missing {label} {key}')
        if report.get('samples'):
            try:
                timebase = report['mach_timebase']
                if not all(isinstance(timebase[key], int) and timebase[key] > 0 for key in ('numer', 'denom')):
                    raise ValueError('Invalid Mach timebase')
                for sample in report['samples']:
                    user, system = sample['user_cpu_ticks'], sample['system_cpu_ticks']
                    if not all(isinstance(value, int) and value >= 0 for value in (user, system)):
                        raise ValueError('Invalid CPU tick counters')
                    if not math.isclose(sample['cpu_seconds'], ticks_to_seconds(user, system, timebase), rel_tol=1e-9, abs_tol=1e-9):
                        failures.append(f'Invalid {label} CPU tick conversion')
                recomputed = summarize(report['samples'])
                for metric, value in recomputed.items():
                    recorded = report.get('metrics', {}).get(metric)
                    if not isinstance(recorded, (int, float)) or not math.isfinite(recorded) or not math.isclose(recorded, value):
                        failures.append(f'Invalid {label} metric {metric}')
            except (KeyError, TypeError, ValueError):
                failures.append(f'Invalid {label} samples')
    for key in ('scenario', 'fixture', 'settings', 'machine', 'configuration',
                'instrumentation', 'interval_seconds', 'requested_seconds', 'warmup_seconds', 'os',
                'schema_version', 'cpu_counter_units', 'mach_timebase'):
        if baseline.get(key) != candidate.get(key) or key not in baseline:
            failures.append(f'Incomparable {key}')
    if baseline.get('configuration') not in ('Release', 'OptimizedProbe'):
        failures.append('Measurements must use Release or explicitly labeled OptimizedProbe')
    if baseline.get('configuration') == 'OptimizedProbe' and baseline.get('instrumentation') != 'supplemental-O-source-probe-v2':
        failures.append('OptimizedProbe requires explicit supplemental instrumentation label')
    if not budgets:
        failures.append('At least one approved metric budget is required')
    for metric, allowance in budgets.items():
        if metric not in baseline.get('metrics', {}) or metric not in candidate.get('metrics', {}):
            failures.append(f'Missing metric {metric}')
        elif not isinstance(allowance, (float, int)) or not math.isfinite(allowance) or allowance < 0:
            failures.append(f'Invalid allowance for {metric}')
        elif candidate['metrics'][metric] > baseline['metrics'][metric] + allowance:
            failures.append(f'{metric} exceeded baseline + {allowance}')
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    sample = commands.add_parser('sample')
    sample.add_argument('--pid', type=int, required=True)
    sample.add_argument('--executable', type=Path, required=True)
    for name in ('scenario', 'fixture', 'settings', 'machine', 'revision', 'instrumentation'):
        sample.add_argument('--' + name, required=True)
    sample.add_argument('--configuration', choices=['Release', 'OptimizedProbe'], default='Release')
    sample.add_argument('--seconds', type=float, default=60)
    sample.add_argument('--interval', type=float, default=1)
    sample.add_argument('--warmup', type=float, default=15)
    sample.add_argument('--output', type=Path, required=True)
    comparison = commands.add_parser('compare')
    comparison.add_argument('baseline', type=Path)
    comparison.add_argument('candidate', type=Path)
    comparison.add_argument('--budgets', type=Path, required=True)
    args = parser.parse_args()
    if args.command == 'compare':
        failures = compare(json.loads(args.baseline.read_text()),
                           json.loads(args.candidate.read_text()),
                           json.loads(args.budgets.read_text()))
        print('\n'.join(failures) if failures else 'Performance budgets passed')
        return bool(failures)
    if platform.system() != 'Darwin':
        parser.error('Sampling requires physical macOS; comparison is portable')
    if not all(math.isfinite(value) for value in (args.interval, args.seconds, args.warmup)) or args.pid <= 0 or args.interval <= 0 or args.seconds < args.interval or args.warmup < 0:
        parser.error('Require PID > 0, seconds >= interval > 0, warmup >= 0')
    executable = args.executable.resolve(strict=True)
    actual, initial = read_process(args.pid)
    if Path(actual).resolve() != executable:
        parser.error('PID executable does not match --executable')
    digest = hashlib.sha256(executable.read_bytes()).hexdigest()
    identity = initial.proc_start_abstime
    timebase = mach_timebase()
    time.sleep(args.warmup)
    started = time.monotonic()
    samples = []
    while True:
        actual, usage = read_process(args.pid)
        if usage.proc_start_abstime != identity or Path(actual).resolve() != executable:
            raise RuntimeError('Process identity changed during measurement')
        elapsed = time.monotonic() - started
        samples.append(dict(elapsed_seconds=elapsed,
                            user_cpu_ticks=usage.user_time, system_cpu_ticks=usage.system_time,
                            cpu_seconds=ticks_to_seconds(usage.user_time, usage.system_time, timebase),
                            rss_bytes=usage.resident_size,
                            footprint_bytes=usage.phys_footprint))
        if elapsed >= args.seconds:
            break
        time.sleep(min(args.interval, args.seconds - elapsed))
    if hashlib.sha256(executable.read_bytes()).hexdigest() != digest:
        raise RuntimeError('Executable changed during measurement')
    report = dict(schema_version=2, cpu_counter_units='mach_absolute_ticks', mach_timebase=timebase,
                  scenario=args.scenario, fixture=args.fixture,
                  settings=args.settings, machine=args.machine, revision=args.revision,
                  configuration=args.configuration, instrumentation=args.instrumentation,
                  interval_seconds=args.interval, requested_seconds=args.seconds,
                  warmup_seconds=args.warmup, pid=args.pid, executable=str(executable),
                  executable_sha256=digest, os=platform.platform(),
                  recorded_at=time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
                  metrics=summarize(samples), samples=samples)
    args.output.write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(report['metrics'], indent=2))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
