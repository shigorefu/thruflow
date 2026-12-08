import copy
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    'performance_sample', Path(__file__).resolve().parents[1] / 'performance_sample.py')
performance = importlib.util.module_from_spec(spec)
spec.loader.exec_module(performance)


class MeasurementTests(unittest.TestCase):
    def setUp(self):
        self.samples = [
            dict(elapsed_seconds=0, cpu_seconds=10, user_cpu_ticks=240000000, system_cpu_ticks=0, rss_bytes=100, footprint_bytes=200),
            dict(elapsed_seconds=1, cpu_seconds=10.1, user_cpu_ticks=242400000, system_cpu_ticks=0, rss_bytes=120, footprint_bytes=220),
            dict(elapsed_seconds=3, cpu_seconds=10.7, user_cpu_ticks=256800000, system_cpu_ticks=0, rss_bytes=110, footprint_bytes=210)]
        self.report = dict(scenario='idle-flow', fixture='empty-in-memory',
                           settings='ja/dark/1280x800', machine='same-device',
                           configuration='Release', instrumentation='none',
                           interval_seconds=1, requested_seconds=3, warmup_seconds=15,
                           revision='abc', executable_sha256='123', samples=self.samples,
                           os='same-os', schema_version=2, cpu_counter_units='mach_absolute_ticks',
                           mach_timebase=dict(numer=125, denom=3),
                           metrics=performance.summarize(self.samples))

    def test_cpu_mean_is_time_weighted_delta_and_peak_is_interval_delta(self):
        metrics = performance.summarize(self.samples)
        self.assertAlmostEqual(metrics['cpu_seconds'], .7)
        self.assertAlmostEqual(metrics['mean_cpu_percent'], 100 * .7 / 3)
        self.assertAlmostEqual(metrics['peak_sampled_cpu_percent'], 30)
        self.assertEqual(metrics['peak_sampled_rss_bytes'], 120)

    def test_approved_budget_passes_but_regression_fails(self):
        candidate = copy.deepcopy(self.report)
        candidate['samples'][-1]['cpu_seconds'] += .3
        candidate['samples'][-1]['user_cpu_ticks'] += 7200000
        candidate['metrics'] = performance.summarize(candidate['samples'])
        self.assertEqual(performance.compare(self.report, candidate, {'mean_cpu_percent': 11}), [])
        self.assertTrue(performance.compare(self.report, candidate, {'mean_cpu_percent': 9}))

    def test_incomparable_state_and_tampered_metrics_fail_closed(self):
        for key, value in [('fixture', 'populated'), ('configuration', 'Debug'),
                           ('machine', 'different'), ('warmup_seconds', 0)]:
            with self.subTest(key=key):
                candidate = copy.deepcopy(self.report)
                candidate[key] = value
                self.assertTrue(performance.compare(self.report, candidate, {'cpu_seconds': 1}))
        candidate = copy.deepcopy(self.report)
        candidate['metrics']['cpu_seconds'] = float('nan')
        self.assertTrue(performance.compare(self.report, candidate, {'cpu_seconds': 1}))

    def test_missing_evidence_unknown_metric_or_invalid_budget_fails(self):
        for budgets in ({}, {'absent': 1}, {'cpu_seconds': -1}, {'cpu_seconds': float('nan')}):
            self.assertTrue(performance.compare(self.report, self.report, budgets))
        for key in ('samples', 'revision', 'executable_sha256'):
            candidate = copy.deepcopy(self.report)
            candidate.pop(key)
            self.assertTrue(performance.compare(self.report, candidate, {'cpu_seconds': 1}))

    def test_nonmonotonic_or_missing_samples_are_rejected(self):
        with self.assertRaises(ValueError):
            performance.summarize(self.samples[:1])
        self.samples[-1]['cpu_seconds'] = 0
        with self.assertRaises(ValueError):
            performance.summarize(self.samples)

    def test_invalid_samples_and_mismatched_os_are_rejected(self):
        candidate = copy.deepcopy(self.report)
        candidate['os'] = 'different-os'
        self.assertTrue(performance.compare(self.report, candidate, {'cpu_seconds': 1}))
        for value in (-1, float('nan'), float('inf')):
            with self.subTest(value=value):
                samples = copy.deepcopy(self.samples)
                samples[0]['rss_bytes'] = value
                with self.assertRaises(ValueError):
                    performance.summarize(samples)

    def test_apple_silicon_ticks_are_converted_and_wrong_units_fail_closed(self):
        self.assertAlmostEqual(performance.ticks_to_seconds(2400000, 0, dict(numer=125, denom=3)), .1)
        self.assertAlmostEqual(performance.ticks_to_seconds(100000000, 0, dict(numer=1, denom=1)), .1)
        candidate = copy.deepcopy(self.report)
        for sample in candidate['samples']:
            sample['cpu_seconds'] = (sample['user_cpu_ticks'] + sample['system_cpu_ticks']) / 1e9
        candidate['metrics'] = performance.summarize(candidate['samples'])
        self.assertTrue(performance.compare(self.report, candidate, {'cpu_seconds': 100}))
        candidate = copy.deepcopy(self.report)
        candidate['schema_version'] = 1
        self.assertTrue(performance.compare(self.report, candidate, {'cpu_seconds': 100}))


if __name__ == '__main__':
    unittest.main()
