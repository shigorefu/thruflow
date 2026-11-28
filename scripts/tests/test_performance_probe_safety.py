import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

DRIVER = Path(__file__).resolve().parents[1] / 'run_performance_probe.py'


class ProbeLaunchSafetyTests(unittest.TestCase):
    def invoke(self, executable, output):
        return subprocess.run([sys.executable, str(DRIVER), '--executable', str(executable),
                               '--scenario', 'active-sync', '--revision', 'fixture',
                               '--machine', 'fixture', '--seconds', '1', '--warmup', '0',
                               '--output', str(output)], capture_output=True, text=True, timeout=10)

    def test_stale_manifest_cannot_launch_and_safe_launch_requires_keychain_bypass(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            executable = root / 'probe'
            executable.write_text('#!/usr/bin/env python3\nimport pathlib, sys\n'
                                  'pathlib.Path(__file__).with_suffix(".args").write_text("\\n".join(sys.argv))\n')
            executable.chmod(0o700)
            manifest = dict(kind='supplemental-headless-flow-probe',
                            executable_sha256=hashlib.sha256(executable.read_bytes()).hexdigest())
            manifest_path = Path(str(executable) + '.build.json')
            manifest_path.write_text(json.dumps(manifest))
            self.assertNotEqual(self.invoke(executable, root / 'run.json').returncode, 0)
            self.assertFalse(executable.with_suffix('.args').exists())
            manifest['keychain_bypass_required'] = True
            manifest_path.write_text(json.dumps(manifest))
            # This fake child deliberately supplies no READY marker or metrics.
            result = self.invoke(executable, root / 'run.json')
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('--uitesting', executable.with_suffix('.args').read_text().splitlines())
            self.assertFalse((root / 'run.json').exists())


if __name__ == '__main__':
    unittest.main()
