#!/usr/bin/env python3
"""Check narrow source boundaries from docs/ARCHITECTURE.md, not runtime safety.

This lexical check does not prove absence of cycles, leaks, races, persistence
work in views, or CPU regressions. It checks every conditional branch on disk.
"""
import argparse
from pathlib import Path
import re

# Existing platform feedback adapter; make this debt explicit rather than grant
# Shared/Application a blanket platform-framework exception.
EXISTING_IMPORTS = {
    ('ThruFlow/Shared/Application/Tasks/TaskCompletionFeedbackPlayer.swift', 'UIKit'),
}
IMPORT = re.compile(r'^\s*(?:@\w+\s+)?import\s+(?:(?:class|struct|enum|protocol|func|var|let|typealias)\s+)?(\w+)', re.M)
WIDGET_STATE = re.compile(r'\b(ModelContainer|ModelContext|ActiveFlowStore|FlowTimerEngine)\s*\(|\bTimer\s*\.\s*publish\s*\(')


def code_only(text):
    return re.sub(r'/\*.*?\*/|//[^\n]*', '', text, flags=re.S)


def validate(root):
    errors = []
    for directory, forbidden in (
        ('ThruFlow/Shared/Domain/Logic', {'SwiftUI', 'AppKit', 'UIKit'}),
        ('ThruFlow/Shared/Application', {'AppKit', 'UIKit'}),
    ):
        if not (root / directory).is_dir():
            errors.append(f'Missing required source directory: {directory}')
            continue
        for path in sorted((root / directory).rglob('*.swift')):
            relative = path.relative_to(root).as_posix()
            for module in IMPORT.findall(code_only(path.read_text())):
                if module in forbidden and (relative, module) not in EXISTING_IMPORTS:
                    errors.append(f'{relative}: forbidden {module} import')
    widgets = root / 'ThruFlowLiveActivity'
    if not widgets.is_dir():
        errors.append('Missing required source directory: ThruFlowLiveActivity')
    for path in sorted(widgets.rglob('*.swift')):
        if WIDGET_STATE.search(code_only(path.read_text())):
            errors.append(f'{path.relative_to(root)}: widget must consume snapshots, not own a store/timer')
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
    args = parser.parse_args()
    failures = validate(args.root)
    print('\n'.join(failures) if failures else 'Architecture source boundaries passed')
    return bool(failures)


if __name__ == '__main__':
    raise SystemExit(main())
