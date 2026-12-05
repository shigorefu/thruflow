#!/usr/bin/env python3
"""Record a Mac Time Profiler trace and summarize the two seconds after Start."""
import argparse
from collections import Counter
from pathlib import Path
import subprocess
import tempfile
import xml.etree.ElementTree as ET


def export_table(trace, schema, directory):
    path = directory / f'{schema}.xml'
    subprocess.run([
        'xcrun', 'xctrace', 'export', '--input', str(trace), '--xpath',
        f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"]' +
        ('[@category="PointsOfInterest"][1]' if schema == 'os-signpost' else ''),
        '--output', str(path)
    ], check=True, stdout=subprocess.DEVNULL)
    root = ET.parse(path)
    ids = {item.get('id'): item for item in root.iter() if 'id' in item.attrib}

    def resolve(item):
        return ids[item.get('ref')] if 'ref' in item.attrib else item

    return root.findall('.//row'), resolve


def analyze(trace, directory, top):
    events, resolve = export_table(trace, 'os-signpost', directory)
    starts = []
    for row in events:
        name = row.find('signpost-name')
        if name is None:
            continue
        name = resolve(name).text
        subsystem = row.find('subsystem')
        if subsystem is None or resolve(subsystem).text != 'com.shigorefu.thruflow.performance':
            continue
        t = int(resolve(row.find('event-time')).text)
        process = resolve(row.find('process')).get('fmt')
        kind = resolve(row.find('event-type')).get('fmt')
        print(f'{t / 1e9:8.3f}s  {process}  {kind}  {name}')
        if name == 'MacFlowStartPressed':
            starts.append((t, process))
    if not starts:
        raise SystemExit('No MacFlowStartPressed marker. Record an idle-to-running start on an instrumented build.')
    samples, resolve = export_table(trace, 'time-profile', directory)
    for start, process in starts:
        leaves, app_frames, callers, total = Counter(), Counter(), Counter(), 0
        for row in samples:
            t = int(resolve(row.find('sample-time')).text)
            if not start <= t < start + 2_000_000_000 or resolve(row.find('process')).get('fmt') != process:
                continue
            trace_node = resolve(row.find('tagged-backtrace'))
            frames = [resolve(frame) for frame in trace_node.findall('frame')]
            if not frames:
                continue
            total += 1
            leaves[frames[0].get('name', '?')] += 1
            app_stack = []
            for frame in frames:
                binary = frame.find('binary')
                name = frame.get('name', '?')
                if binary is not None and resolve(binary).get('name') == 'ThruFlow' and name not in ('main', 'static ThruFlowApp.$main()'):
                    app_stack.append(name)
            if app_stack:
                app_frames[app_stack[0]] += 1
                callers.update(set(app_stack))
        if not total:
            raise SystemExit('No symbolized frames in the start window. Check the target and trace in Instruments.')
        print(f'\n{process}: {total} sampled stacks in the first two seconds after {start / 1e9:.3f}s')
        for title, counts in [('Executing frame', leaves), ('Nearest ThruFlow frame on stack', app_frames),
                              ('ThruFlow functions anywhere on stack (overlapping)', callers)]:
            print(title)
            for frame, count in counts.most_common(top):
                print(f'  {count:5d}  {count / total:6.1%}  {frame}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('trace', type=Path, help='New .trace path, or an existing recording to analyze')
    parser.add_argument('--pid', type=int, help='Attach to this running ThruFlow process and record first')
    parser.add_argument('--seconds', type=int, default=20)
    parser.add_argument('--top', type=int, default=10, help='Number of functions to show in each ranking')
    args = parser.parse_args()
    if args.top < 1:
        parser.error('--top must be positive')
    if args.pid is not None:
        if args.trace.exists() or args.pid < 1 or args.seconds < 3:
            parser.error('Recording requires a new trace path, positive PID and at least three seconds')
        print('Press Start in Flow once Instruments reports recording has begun.', flush=True)
        subprocess.run(['xcrun', 'xctrace', 'record', '--template', 'Time Profiler', '--attach',
                        str(args.pid), '--time-limit', f'{args.seconds}s', '--output', str(args.trace)], check=True)
    with tempfile.TemporaryDirectory() as directory:
        analyze(args.trace, Path(directory), args.top)


if __name__ == '__main__':
    main()
