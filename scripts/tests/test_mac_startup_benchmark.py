"""Portable math/driver checks; never launches the app or samples host processes."""
import importlib.util
import copy
import datetime
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock

SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
spec = importlib.util.spec_from_file_location('startup', SCRIPTS / 'run_mac_startup_benchmark.py')
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)


class StartupMetricTests(unittest.TestCase):
    def samples(self, times, cpus):
        return [dict(monotonic_seconds=t, cpu_seconds=c, rss_bytes=100, footprint_bytes=200)
                for t, c in zip(times, cpus)]

    def test_constant_load_uses_kernel_cpu_seconds_and_one_core_percent(self):
        samples = self.samples([99, 100, 101, 102, 105, 110, 130, 131],
                               [10, 10.5, 11, 11.5, 13, 15.5, 25.5, 26])
        result = benchmark.startup_metrics(samples, 100)
        self.assertAlmostEqual(result['first_2s_cpu_seconds'], 1)
        self.assertAlmostEqual(result['first_2s_mean_cpu_percent'], 50)
        self.assertAlmostEqual(result['startup_0_5s_max_rolling_1s_cpu_percent'], 50)
        self.assertAlmostEqual(result['mean_5_30s_cpu_percent'], 50)

    def test_peak_window_can_end_at_a_sample_knot(self):
        # The maximum 1s window starts .2s before the burst's final sample.
        samples = self.samples([-.1, 0, .2, .9, 1.2, 2, 5, 30, 30.1],
                               [1, 1, 1, 1.7, 2.3, 2.3, 2.3, 2.3, 2.3])
        result = benchmark.startup_metrics(samples, 0)
        self.assertAlmostEqual(result['startup_0_5s_max_rolling_1s_cpu_percent'], 130)
        self.assertAlmostEqual(result['startup_peak_window_start_seconds'], .2)
        self.assertAlmostEqual(result['first_2s_cpu_seconds'], 1.3)
        self.assertEqual(result['mean_5_30s_cpu_percent'], 0)

    def test_missing_coverage_and_nonmonotonic_counters_fail(self):
        with self.assertRaises(ValueError):
            benchmark.startup_metrics(self.samples([0, 2, 5, 29], [0, 1, 2, 3]), 0)
        with self.assertRaises(ValueError):
            benchmark.startup_metrics(self.samples([0, 2, 5, 30], [0, 1, .5, 3]), 0)

    def test_visibility_fails_closed(self):
        for event in ({}, {'exposure': {'active': True}}, {'exposure': {'visible': False}}):
            with self.assertRaises(RuntimeError):
                benchmark.check_visible(event)
        benchmark.check_visible({'exposure': {'visible': True}})

    def test_cleanup_terminates_only_the_supplied_owned_child(self):
        child = Mock()
        child.poll.return_value = None
        benchmark.stop(child)
        child.terminate.assert_called_once_with()
        child.wait.assert_called_once_with(timeout=5)
        child.kill.assert_not_called()
        benchmark.stop(None)


class ComparisonTests(unittest.TestCase):
    def setUp(self):
        digest = 'a' * 64
        exposure = dict(visible=True, active=True, locked=False, uncovered_grid_points=120,
                        grid_points=120, x=0, y=0, width=1000, height=700)
        samples = [dict(monotonic_seconds=t, cpu_seconds=100 + t / 2,
                        user_cpu_ticks=int((100 + t / 2) * 1e9), system_cpu_ticks=0,
                        rss_bytes=100, footprint_bytes=200) for t in (99, 100, 101, 102, 105, 110, 130, 131)]
        metrics = benchmark.startup_metrics(samples, 100)
        run = dict(number=1, press=dict(status=0, before=100, after=100.01),
                   ready=dict(exposure=exposure), exposure_checks=[dict(exposure=exposure)],
                   final=dict(running=True, stream=True, exposure=exposure), samples=samples, metrics=metrics)
        self.report = dict(schema_version=1, status='complete', recorded_at='2026-12-04T03:00:00Z',
                           scenario='visible-flow-start-fresh-launch', configuration='Release-with-DEBUG-fixture-hooks',
                           fixture=dict(kind='in-memory'), machine=dict(model='same-machine'),
                           instrumentation=dict(sampler_sha256=digest), mach_timebase=dict(numer=1, denom=1),
                           build=dict(kind='isolated-mac-startup-benchmark-v1', built_at='2026-12-04T02:00:00Z',
                                      xcode='Xcode test', executable_sha256=digest,
                                      source=dict(source_sha256=digest, fixture_sources={'fixture': digest}),
                                      command=['xcodebuild', 'build', '-derivedDataPath', '/tmp/first'] + benchmark.BUILD_SETTINGS),
                           runs=[run], median_metrics=metrics)
        self.now = datetime.datetime(2026, 12, 4, 4, tzinfo=datetime.timezone.utc)

    def test_equal_reports_have_deltas_without_invented_budget(self):
        result = benchmark.compare_reports(self.report, self.report, now=self.now)
        self.assertEqual(result['budget_status'], 'not-configured')
        self.assertTrue(all(row['delta'] == 0 for row in result['metrics']))
        self.assertEqual(benchmark.compare_reports(self.report, self.report, {'first_2s_cpu_seconds': 0}, now=self.now)['budget_status'], 'passed')

    def test_source_build_output_location_and_executable_may_differ(self):
        current = copy.deepcopy(self.report)
        current['build']['command'][3] = '/tmp/second'
        current['build']['source']['source_sha256'] = 'b' * 64
        current['build']['executable_sha256'] = 'c' * 64
        self.assertTrue(benchmark.compare_reports(self.report, current, now=self.now)['comparable'])

    def test_changed_machine_fixture_instrumentation_or_build_flags_rejected(self):
        for key in ('machine', 'fixture', 'instrumentation'):
            current = copy.deepcopy(self.report)
            current[key]['changed'] = True
            with self.subTest(key=key), self.assertRaises(ValueError):
                benchmark.compare_reports(self.report, current, now=self.now)
        current = copy.deepcopy(self.report)
        current['build']['command'].append('OTHER_FLAG=YES')
        with self.assertRaises(ValueError):
            benchmark.compare_reports(self.report, current, now=self.now)

    def test_failed_tampered_ticks_metrics_medians_or_visibility_rejected(self):
        changes = [lambda r: r.update(status='failed'),
                   lambda r: r['runs'][0]['samples'][1].update(user_cpu_ticks=0),
                   lambda r: r['runs'][0]['metrics'].update(first_2s_cpu_seconds=900),
                   lambda r: r.update(median_metrics=dict(first_2s_cpu_seconds=900)),
                   lambda r: r['runs'][0]['final'].update(running=False),
                   lambda r: r['runs'][0]['ready']['exposure'].update(visible=False)]
        for change in changes:
            current = copy.deepcopy(self.report)
            change(current)
            with self.subTest(change=change), self.assertRaises(ValueError):
                benchmark.compare_reports(self.report, current, now=self.now)

    def test_geometry_age_and_unrecognized_margins_rejected(self):
        current = copy.deepcopy(self.report)
        current['runs'][0]['ready']['exposure']['width'] = 900
        with self.assertRaises(ValueError):
            benchmark.compare_reports(self.report, current, now=self.now)
        with self.assertRaises(ValueError):
            benchmark.compare_reports(self.report, self.report, max_age_hours=.5, now=self.now)
        for margins in ({'absent': 1}, {'first_2s_cpu_seconds': -1}, {'first_2s_cpu_seconds': float('nan')}):
            with self.subTest(margins=margins), self.assertRaises(ValueError):
                benchmark.compare_reports(self.report, self.report, margins, now=self.now)

    def test_explicit_budget_detects_increase_from_raw_samples(self):
        current = copy.deepcopy(self.report)
        run = current['runs'][0]
        for sample in run['samples']:
            sample['cpu_seconds'] *= 2
            sample['user_cpu_ticks'] *= 2
        run['metrics'] = benchmark.startup_metrics(run['samples'], run['press']['before'])
        current['median_metrics'] = run['metrics']
        result = benchmark.compare_reports(self.report, current, {'first_2s_cpu_seconds': .2}, now=self.now)
        self.assertEqual(result['budget_status'], 'failed')
        self.assertEqual(result['exceeded_metrics'], ['first_2s_cpu_seconds'])


if __name__ == '__main__':
    unittest.main()
