import importlib.util
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location(
    'check_architecture', Path(__file__).resolve().parents[1] / 'check_architecture.py')
architecture = importlib.util.module_from_spec(spec)
spec.loader.exec_module(architecture)


class ArchitectureTests(unittest.TestCase):
    def test_project_and_nonexistent_root(self):
        self.assertEqual(architecture.validate(Path(__file__).resolve().parents[2]), [])
        with tempfile.TemporaryDirectory() as directory:
            self.assertTrue(architecture.validate(Path(directory)))

    def test_conditional_platform_import_and_widget_store_are_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for path in ('ThruFlow/Shared/Domain/Logic', 'ThruFlow/Shared/Application', 'ThruFlowLiveActivity'):
                (root / path).mkdir(parents=True)
            domain = root / 'ThruFlow/Shared/Domain/Logic/Test.swift'
            domain.write_text('// import UIKit\n/* import SwiftUI */\nimport Foundation\n')
            self.assertEqual(architecture.validate(root), [])
            domain.write_text('#if os(iOS)\n@preconcurrency import struct UIKit.UIEdgeInsets\n#endif\n')
            self.assertIn('forbidden UIKit', '\n'.join(architecture.validate(root)))
            domain.unlink()
            widget = root / 'ThruFlowLiveActivity/Test.swift'
            for statement in ('let c = ModelContext(container)', 'let e = FlowTimerEngine()',
                              'let s = ActiveFlowStore()', 'let t = Timer . publish (every: 1)'):
                widget.write_text(statement)
                self.assertTrue(architecture.validate(root), statement)

    def test_exception_is_limited_to_known_file_and_module(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for path in ('ThruFlow/Shared/Domain/Logic', 'ThruFlow/Shared/Application/Tasks', 'ThruFlowLiveActivity'):
                (root / path).mkdir(parents=True)
            adapter = root / 'ThruFlow/Shared/Application/Tasks/TaskCompletionFeedbackPlayer.swift'
            adapter.write_text('import UIKit\n')
            self.assertEqual(architecture.validate(root), [])
            adapter.write_text('import AppKit\n')
            self.assertTrue(architecture.validate(root))


if __name__ == '__main__':
    unittest.main()
