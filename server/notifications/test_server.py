from contextlib import closing
import http.client
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch, PropertyMock
import uuid

import server

SECRET = "a" * 64
OTHER_SECRET = "b" * 64
TOKEN = "c" * 64
INSTALLATION = str(uuid.uuid4())
REGISTRATION = {"token": TOKEN, "environment": "sandbox", "platform": "macOS"}


def event(fire_at=1000, identifier="flow.focusFinished.test", version=None, **changes):
    value = {"identifier": identifier, "version": version or str(uuid.uuid4()), "fireAt": fire_at,
             "title": "Focus finished", "body": "", "badge": 1}
    value.update(changes)
    return value


def snapshot(events, revision=1):
    return {"revision": revision, "events": events}


def live_event(fire_at=1000, **changes):
    value = {"activityID": str(uuid.uuid4()), "token": "d" * 64, "environment": "sandbox",
             "sessionID": str(uuid.uuid4()), "version": str(uuid.uuid4()),
             "modeRawValue": "twentyFiveFive", "status": "focus", "timerKind": "focus",
             "timerStartedAt": fire_at - 61 - server.REFERENCE_DATE_OFFSET,
             "plannedEndAt": fire_at - 1 - server.REFERENCE_DATE_OFFSET}
    value.update(changes)
    return value


def live_snapshot(value, revision=1):
    return {"revision": revision, "event": value}


class FakeAPNs:
    def __init__(self, responses=None, ready=True):
        self.ready = ready
        self.responses = list(responses or [200])
        self.sent = []
        self.before_send = None

    def send(self, value, now):
        self.sent.append(dict(value))
        if self.before_send:
            self.before_send(value)
        return self.responses.pop(0) if self.responses else 503


class StoreTests(unittest.TestCase):
    def setUp(self):
        self.store = server.Store(":memory:")
        self.store.register(INSTALLATION, SECRET, REGISTRATION, 999)

    def tearDown(self):
        self.store.close()

    def row(self):
        return self.store.db.execute("SELECT * FROM events").fetchone()

    def test_authentication_is_per_installation_and_secret_is_hashed(self):
        self.assertNotEqual(self.store.db.execute("SELECT secret_hash FROM installations").fetchone()[0], SECRET)
        with self.assertRaises(server.RequestError) as error:
            self.store.replace(INSTALLATION, OTHER_SECRET, snapshot([]), 999)
        self.assertEqual(error.exception.status, 401)
        with self.assertRaises(server.RequestError):
            self.store.replace(str(uuid.uuid4()), SECRET, snapshot([]), 999)
        self.assertIsNone(self.store.db.execute("SELECT revision FROM installations").fetchone()[0])

    def test_revoke_erases_schedules_and_invalidates_inflight_work(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        claimed = self.store.claim(1000)
        with self.assertRaises(server.RequestError):
            self.store.revoke(INSTALLATION, OTHER_SECRET, 1000)
        self.assertTrue(self.store.current(claimed))
        self.store.revoke(INSTALLATION, SECRET, 1000)
        self.assertFalse(self.store.current(claimed))
        self.store.finish(claimed, 503, 1001)
        self.assertIsNone(self.store.claim(1001))
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM events").fetchone()[0], 0)
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM installations").fetchone()[0], 0)
        self.store.revoke(INSTALLATION, SECRET, 1001)
        with self.assertRaises(server.RequestError) as error:
            self.store.register(INSTALLATION, SECRET, REGISTRATION, 1001)
        self.assertEqual(error.exception.status, 410)
        with self.assertRaises(server.RequestError):
            self.store.replace(INSTALLATION, SECRET, snapshot([], 2), 1001)

    def test_revoke_before_first_enrollment_blocks_late_registration_and_is_scoped(self):
        other = str(uuid.uuid4())
        self.store.revoke(other, OTHER_SECRET, 1000)
        with self.assertRaises(server.RequestError):
            self.store.register(other, OTHER_SECRET, REGISTRATION, 1001)
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 1001)
        self.assertIsNotNone(self.store.claim(1001))
        self.assertEqual(self.store.db.execute("SELECT secret_hash FROM revoked_installations WHERE id=?", (other,)).fetchone()[0], self.store.secret_hash(OTHER_SECRET))

    def test_revocation_tombstones_are_bounded_and_expire_without_private_data(self):
        self.store.enrollment_limit = 2
        other = str(uuid.uuid4())
        self.store.revoke(other, OTHER_SECRET, 1000)
        with self.assertRaises(server.RequestError):
            self.store.register(str(uuid.uuid4()), SECRET, REGISTRATION, 1001)
        with self.assertRaises(server.RequestError):
            self.store.revoke(str(uuid.uuid4()), SECRET, 1001)
        self.store.revoke(INSTALLATION, SECRET, 1001)
        self.store.maintain(1002 + 90 * 86400)
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM revoked_installations").fetchone()[0], 0)

    def test_snapshot_strict_revision_idempotence_and_reordered_event_equivalence(self):
        events = [event(), event(identifier="task.reminder.test")]
        self.store.replace(INSTALLATION, SECRET, snapshot(events, 2), 999)
        self.store.replace(INSTALLATION, SECRET, snapshot(list(reversed(events)), 2), 999)
        for value in (snapshot([], 1), snapshot([], 2)):
            with self.assertRaises(server.RequestError) as error:
                self.store.replace(INSTALLATION, SECRET, value, 999)
            self.assertEqual(error.exception.status, 409)
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM events").fetchone()[0], 2)

    def test_cancel_tombstone_blocks_old_snapshot_and_claimed_completion(self):
        value = event()
        self.store.replace(INSTALLATION, SECRET, snapshot([value]), 999)
        claimed = self.store.claim(1000)
        self.store.replace(INSTALLATION, SECRET, snapshot([], 2), 1000)
        self.assertFalse(self.store.current(claimed))
        self.store.finish(claimed, 200, 1000)
        self.assertEqual(self.row()["state"], "cancelled")
        self.assertEqual(self.row()["title"], "")
        with self.assertRaises(server.RequestError):
            self.store.replace(INSTALLATION, SECRET, snapshot([value]), 1000)

    def test_reschedule_guard_preserves_new_generation_when_old_send_finishes(self):
        old, new = event(), event(fire_at=1010)
        self.store.replace(INSTALLATION, SECRET, snapshot([old]), 999)
        claimed = self.store.claim(1000)
        self.store.replace(INSTALLATION, SECRET, snapshot([new], 2), 1000)
        self.store.finish(claimed, 200, 1000)
        self.assertEqual(self.row()["version"], new["version"])
        self.assertEqual(self.row()["state"], "queued")
        self.assertIsNone(self.store.claim(1000))

    def test_sent_content_is_purged_and_same_version_is_not_resent(self):
        value = event(body="Temporary contents")
        self.store.replace(INSTALLATION, SECRET, snapshot([value]), 999)
        claimed = self.store.claim(1000)
        self.store.finish(claimed, 200, 1000)
        self.assertEqual((self.row()["title"], self.row()["body"]), ("", ""))
        self.store.replace(INSTALLATION, SECRET, snapshot([value], 2), 1001)
        self.assertIsNone(self.store.claim(1001))
        changed = dict(value, title="changed")
        with self.assertRaises(server.RequestError):
            self.store.replace(INSTALLATION, SECRET, snapshot([changed], 3), 1001)

    def test_failed_snapshot_rolls_back_cancellation(self):
        first, second = event(), event(identifier="task.reminder.test")
        self.store.replace(INSTALLATION, SECRET, snapshot([first, second]), 999)
        with self.assertRaises(server.RequestError):
            self.store.replace(INSTALLATION, SECRET, snapshot([dict(first, title="different")], 2), 999)
        rows = self.store.db.execute("SELECT state FROM events").fetchall()
        self.assertEqual([row[0] for row in rows], ["queued", "queued"])

    def test_token_rotation_invalidates_claim_and_requeues_current_event(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        claimed = self.store.claim(1000)
        self.store.register(INSTALLATION, SECRET, dict(REGISTRATION, token="d" * 64), 1000)
        self.assertFalse(self.store.current(claimed))
        again = self.store.claim(1000)
        self.assertEqual(again["token"], "d" * 64)

    def test_enrollment_cap_existing_registration_and_other_installation_isolation(self):
        self.store.enrollment_limit = 1
        self.store.register(INSTALLATION, SECRET, REGISTRATION, 1000)
        with self.assertRaises(server.RequestError) as error:
            self.store.register(str(uuid.uuid4()), OTHER_SECRET, REGISTRATION, 1000)
        self.assertEqual(error.exception.code, "enrollment_full")
        self.store.enrollment_limit = 2
        other = str(uuid.uuid4())
        self.store.register(other, OTHER_SECRET, REGISTRATION, 1000)
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 1000)
        self.store.replace(other, OTHER_SECRET, snapshot([]), 1000)
        self.assertEqual(self.row()["state"], "queued")

    def test_expiration_and_retention_remove_sensitive_contents(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        self.assertIsNone(self.store.claim(1026))
        self.assertEqual(self.row()["state"], "expired")
        self.assertEqual(self.row()["title"], "")
        self.store.maintain(1026 + 8 * 86400)
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM events").fetchone()[0], 0)
        self.store.maintain(1026 + 91 * 86400)
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM installations").fetchone()[0], 0)

    def test_restart_recovers_claim_but_respects_deadline(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = str(Path(temporary) / "queue.sqlite3")
            store = server.Store(path)
            store.register(INSTALLATION, SECRET, REGISTRATION, 999)
            store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
            store.claim(1000)
            store.close()
            store = server.Store(path)
            self.assertIsNotNone(store.claim(1001))
            store.close()
            store = server.Store(path)
            self.assertIsNone(store.claim(1026))
            store.close()


class ValidationTests(unittest.TestCase):
    def test_limits_and_nonfinite_dates(self):
        invalid_events = [event(fire_at=float("nan")), event(fire_at=float("inf")), event(fire_at=-1),
                          event(fire_at=server.MAX_HORIZON + 1001), event(identifier="bad/identifier"),
                          event(version="wrong"), event(title="x" * 1025), event(body="x" * 2049), event(badge=True)]
        for value in invalid_events:
            with self.subTest(value=value), self.assertRaises(server.RequestError):
                server.validate_events(snapshot([value]), 1000)
        for value in [snapshot([event()] * 2), snapshot([event(identifier=str(i)) for i in range(65)]),
                      snapshot([], True), snapshot([], 2**63), snapshot([], -1)]:
            with self.assertRaises(server.RequestError):
                server.validate_events(value, 1000)

    def test_apns_payload_has_matching_version_and_original_time(self):
        value = event(title="お疲れ様です。")
        payload = server.apns_payload(value)
        self.assertEqual(payload["local_identifier"], value["identifier"])
        self.assertEqual(payload["event_version"], value["version"])
        self.assertEqual(payload["fire_at"], value["fireAt"])
        self.assertEqual(payload["aps"]["mutable-content"], 1)
        self.assertEqual(payload["aps"]["badge"], 1)
        task = event(identifier="task.reminder.test.delivery." + str(uuid.uuid4()), badge=0)
        server.validate_events(snapshot([task]), 1000)
        self.assertNotIn("badge", server.apns_payload(task)["aps"])

    def test_der_conversion_zero_padding_and_rejection(self):
        r, s = b"\x00\x80" + b"a" * 31, b"\x01" * 31
        signature = b"\x30" + bytes([4 + len(r) + len(s)]) + b"\x02" + bytes([len(r)]) + r + b"\x02" + bytes([len(s)]) + s
        raw = server.der_to_raw(signature)
        self.assertEqual(len(raw), 64)
        self.assertEqual(raw[:32], r[1:])
        self.assertEqual(raw[32:], b"\x00" + s)
        for invalid in (b"", b"\x30\x02\x02\x00", signature + b"\x00"):
            with self.assertRaises(ValueError):
                server.der_to_raw(invalid)

    def test_real_openssl_es256_jwt_roundtrip(self):
        import base64
        with tempfile.TemporaryDirectory() as temporary:
            key = Path(temporary) / "fixture.p8"
            public = Path(temporary) / "fixture.pub"
            subprocess.run(["openssl", "genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256", "-out", str(key)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(["openssl", "pkey", "-in", str(key), "-pubout", "-out", str(public)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            with patch.dict(os.environ, {"APNS_KEY_PATH": str(key), "APNS_KEY_ID": "ABCDEFGHIJ", "APNS_TEAM_ID": "ABCDEFGHIJ"}, clear=True):
                apns = server.APNs()
                self.assertTrue(apns.ready)
                token = apns.authorization(time.time())
            header, claims, signature = token.split(".")
            decode = lambda value: base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))
            self.assertEqual(json.loads(decode(header)), {"alg": "ES256", "kid": "ABCDEFGHIJ"})
            self.assertEqual(json.loads(decode(claims))["iss"], "ABCDEFGHIJ")
            raw = decode(signature)
            self.assertEqual(len(raw), 64)
            def integer(value):
                value = value.lstrip(b"\x00") or b"\x00"
                if value[0] & 0x80:
                    value = b"\x00" + value
                return b"\x02" + bytes([len(value)]) + value
            encoded = integer(raw[:32]) + integer(raw[32:])
            der = b"\x30" + bytes([len(encoded)]) + encoded
            signature_path = Path(temporary) / "fixture.sig"
            signature_path.write_bytes(der)
            verified = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(public), "-signature", str(signature_path)],
                                      input=(header + "." + claims).encode(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            self.assertEqual(verified.returncode, 0)

    def test_no_credentials_not_ready_and_curl_private_values_use_stdin(self):
        with patch.dict(os.environ, {}, clear=True):
            self.assertFalse(server.APNs().ready)
        apns = server.APNs()
        apns.jwt, apns.jwt_at = "private.jwt.value", 1000
        value = dict(event(title="通知"), installation=INSTALLATION, token=TOKEN, environment="sandbox", fire_at=1000)
        with patch.object(server.APNs, "ready", new_callable=unittest.mock.PropertyMock, return_value=True), \
             patch.object(server.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"200")) as run:
            self.assertEqual(apns.send(value, 1000), 200)
        args, kwargs = run.call_args
        self.assertNotIn(TOKEN, " ".join(args[0]))
        self.assertNotIn(apns.jwt, " ".join(args[0]))
        self.assertIn(TOKEN.encode(), kwargs["input"])
        self.assertIn("通知".encode(), kwargs["input"])
        self.assertNotIn(b"\\u901a", kwargs["input"])


class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.store = server.Store(":memory:")
        self.store.register(INSTALLATION, SECRET, REGISTRATION, 999)
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        self.now = 1000

    def tearDown(self):
        self.store.close()

    def test_retry_is_bounded_and_ends_before_local_grace(self):
        apns = FakeAPNs([503] * 10)
        worker = server.Worker(self.store, apns, lambda: self.now)
        for due in (1000, 1001, 1003, 1007, 1015):
            self.now = due
            self.assertTrue(worker.step())
        self.now = 1024
        self.assertFalse(worker.step())
        row = self.store.db.execute("SELECT * FROM events").fetchone()
        self.assertEqual((len(apns.sent), row["state"], row["body"]), (5, "expired", ""))

    def test_permanent_failure_does_not_retry(self):
        apns = FakeAPNs([400])
        worker = server.Worker(self.store, apns, lambda: self.now)
        worker.step()
        self.now += 1
        self.assertFalse(worker.step())
        self.assertEqual(len(apns.sent), 1)

    def test_cancellation_while_transport_inflight_does_not_restore_event(self):
        apns = FakeAPNs()
        apns.before_send = lambda _: self.store.replace(INSTALLATION, SECRET, snapshot([], 2), self.now)
        worker = server.Worker(self.store, apns, lambda: self.now)
        worker.step()
        self.assertEqual(self.store.db.execute("SELECT state FROM events").fetchone()[0], "cancelled")
        self.assertFalse(worker.step())

    def test_unregistered_token_is_disabled_without_affecting_other_installations(self):
        apns = FakeAPNs([410])
        server.Worker(self.store, apns, lambda: self.now).step()
        self.assertEqual(self.store.db.execute("SELECT token FROM installations").fetchone()[0], "")

    def test_overdue_restart_never_sends(self):
        apns = FakeAPNs()
        self.now = 1026
        self.assertFalse(server.Worker(self.store, apns, lambda: self.now).step())
        self.assertEqual(apns.sent, [])


class SchedulingTests(unittest.TestCase):
    def setUp(self):
        self.store = server.Store(":memory:")
        self.store.register(INSTALLATION, SECRET, REGISTRATION, 999)
        self.apns = FakeAPNs()
        self.worker = server.Worker(self.store, self.apns, lambda: 1000)

    def tearDown(self):
        self.store.close()

    def collect_waits(self, limit=1):
        waits = []
        def wait(generation, stopped, timeout):
            waits.append(timeout)
            if len(waits) >= limit:
                self.worker.stop()
        self.store.wait = wait
        return waits

    def test_empty_worker_waits_for_maintenance_without_polling(self):
        waits = self.collect_waits()
        with patch.object(self.store, "claim", wraps=self.store.claim) as claim:
            self.worker.run()
        self.assertEqual(waits, [3600])
        self.assertEqual(claim.call_count, 1)

    def test_wait_uses_nearest_event_and_retry_deadline(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event(1100), event(1050, identifier="earlier")]), 999)
        self.assertEqual(self.store.next_deadline(), 1050)
        waits = self.collect_waits()
        self.worker.run()
        self.assertEqual(waits, [50])
        self.store.replace(INSTALLATION, SECRET, snapshot([event(1000)], 2), 1000)
        self.apns.responses = [503]
        self.worker.step()
        self.assertEqual(self.store.next_deadline(), 1001)

    def test_commit_between_empty_claim_and_wait_is_not_lost(self):
        original_wait = self.store.wait
        calls = []
        def wait(generation, stopped, timeout):
            calls.append(timeout)
            if len(calls) == 1:
                self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 1000)
                # A lost wake would block for an hour here.
                original_wait(generation, stopped, 0.1)
            else:
                self.worker.stop()
        self.store.wait = wait
        self.worker.run()
        self.assertEqual(len(self.apns.sent), 1)
        self.assertEqual(len(calls), 2)

    def test_sleeping_worker_wakes_for_committed_earlier_schedule_and_stops(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event(2000)]), 999)
        waiting, sent = threading.Event(), threading.Event()
        original_wait = self.store.wait
        def wait(*args):
            waiting.set()
            original_wait(*args)
        self.store.wait = wait
        self.apns.before_send = lambda _: sent.set()
        thread = threading.Thread(target=self.worker.run)
        thread.start()
        try:
            self.assertTrue(waiting.wait(1))
            self.store.replace(INSTALLATION, SECRET, snapshot([event()], 2), 1000)
            self.assertTrue(sent.wait(1))
        finally:
            self.worker.stop()
            thread.join(1)
        self.assertFalse(thread.is_alive())
        self.assertEqual(len(self.apns.sent), 1)

    def test_only_committed_writes_advance_generation(self):
        generation = self.store.generation
        value = snapshot([event()])
        self.store.replace(INSTALLATION, SECRET, value, 999)
        self.assertGreater(self.store.generation, generation)
        generation = self.store.generation
        self.store.replace(INSTALLATION, SECRET, value, 999)
        with self.assertRaises(server.RequestError):
            self.store.replace(INSTALLATION, OTHER_SECRET, snapshot([], 2), 999)
        self.assertEqual(self.store.generation, generation)
        self.store.revoke(INSTALLATION, SECRET, 1000)
        self.assertGreater(self.store.generation, generation)

    def test_token_disable_waits_until_expiry_instead_of_spinning(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event(), event(1001, identifier="second")]), 999)
        self.apns.responses = [410]
        self.worker.step()
        self.assertGreater(self.store.next_deadline(), 1026)
        self.assertAlmostEqual(self.store.next_deadline(), 1026)
        self.assertIsNone(self.store.claim(1026.001))
        self.assertIsNone(self.store.next_deadline())

    def test_transient_store_failures_back_off_and_worker_survives(self):
        for name in ("maintain", "claim", "next_deadline"):
            with self.subTest(operation=name):
                self.worker = server.Worker(self.store, self.apns, lambda: 1000)
                waits = self.collect_waits(2)
                original = getattr(self.store, name)
                calls = []
                def flaky(*args):
                    calls.append(args)
                    if len(calls) == 1:
                        raise server.sqlite3.OperationalError("fixture busy")
                    return original(*args)
                with patch.object(self.store, name, side_effect=flaky):
                    self.worker.run()
                self.assertEqual(waits, [1, 3600])

    def test_failed_current_lookup_retains_claim_for_next_step(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        with patch.object(self.store, "current", side_effect=server.sqlite3.OperationalError("fixture busy")):
            with self.assertRaises(server.sqlite3.Error):
                self.worker.step()
        self.assertTrue(self.worker.step())
        self.assertEqual(len(self.apns.sent), 1)
        self.assertEqual(self.store.db.execute("SELECT state FROM events").fetchone()[0], "sent")

    def test_failed_finish_is_retried_without_duplicate_transport(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        waits = self.collect_waits(2)
        original = self.store.finish
        calls = []
        def flaky(*args):
            calls.append(args)
            if len(calls) == 1:
                raise server.sqlite3.OperationalError("fixture busy")
            return original(*args)
        with patch.object(self.store, "finish", side_effect=flaky):
            self.worker.run()
        self.assertEqual(waits, [1, 3600])
        self.assertEqual(len(self.apns.sent), 1)
        self.assertEqual(self.store.db.execute("SELECT state FROM events").fetchone()[0], "sent")

    def test_recovered_claim_past_deadline_expires_without_transport(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        with patch.object(self.store, "current", side_effect=server.sqlite3.OperationalError("fixture busy")):
            with self.assertRaises(server.sqlite3.Error):
                self.worker.step()
        self.worker.clock = lambda: 1026
        self.worker.step()
        self.assertEqual(self.apns.sent, [])
        self.assertEqual(self.store.db.execute("SELECT state FROM events").fetchone()[0], "expired")

    def test_token_disable_and_delivery_finish_roll_back_together(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        self.apns.responses = [410]
        self.store.db.execute("""CREATE TEMP TRIGGER fail_disable BEFORE UPDATE OF token ON installations
            BEGIN SELECT RAISE(FAIL, 'fixture busy'); END""")
        with self.assertRaises(server.sqlite3.Error):
            self.worker.step()
        self.assertEqual(self.store.db.execute("SELECT state FROM events").fetchone()[0], "sending")
        self.assertEqual(self.store.db.execute("SELECT token FROM installations").fetchone()[0], TOKEN)
        self.store.db.execute("DROP TRIGGER fail_disable")
        self.worker.step()
        self.assertEqual(len(self.apns.sent), 1)
        self.assertEqual(self.store.db.execute("SELECT state FROM events").fetchone()[0], "expired")
        self.assertEqual(self.store.db.execute("SELECT token FROM installations").fetchone()[0], "")

    def test_second_process_cannot_reset_inflight_event(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = str(Path(temporary) / "queue.sqlite3")
            store = server.Store(path)
            try:
                store.register(INSTALLATION, SECRET, REGISTRATION, 999)
                store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
                claimed = store.claim(1000)
                result = subprocess.run([__import__("sys").executable, "-c",
                    "import server,sys; server.Store(sys.argv[1])", path],
                    cwd=Path(server.__file__).parent, capture_output=True, timeout=3)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(b"already has a service owner", result.stderr)
                self.assertTrue(store.current(claimed))
                # Ordinary read-only SQLite inspection remains supported.
                with closing(server.sqlite3.connect("file:" + path + "?mode=ro", uri=True)) as reader:
                    self.assertEqual(reader.execute("SELECT state FROM events").fetchone()[0], "sending")
            finally:
                store.close()
            reopened = server.Store(path)
            try:
                self.assertIsNotNone(reopened.claim(1001))
            finally:
                reopened.close()


class LiveActivityTests(unittest.TestCase):
    def setUp(self):
        self.store = server.Store(":memory:")
        self.store.register(INSTALLATION, SECRET, dict(REGISTRATION, platform="iOS"), 999)

    def tearDown(self):
        self.store.close()

    def put(self, value, revision=1, now=999):
        return self.store.replace_live_activity(INSTALLATION, SECRET, live_snapshot(value, revision), now)

    def test_lanes_have_independent_revisions_and_cancellations(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event(1001)], 7), 999)
        self.put(live_event(), 1)
        self.assertEqual(self.store.revision(INSTALLATION, SECRET), 7)
        self.assertEqual(self.store.live_activity_revision(INSTALLATION, SECRET), 1)
        self.store.replace(INSTALLATION, SECRET, snapshot([], 8), 999)
        claimed = self.store.claim(1000)
        self.assertEqual(claimed["transport_kind"], "liveactivity")
        self.assertTrue(self.store.current(claimed))
        self.put(None, 2, 1000)
        self.assertFalse(self.store.current(claimed))
        self.store.replace(INSTALLATION, SECRET, snapshot([event(1001)], 9), 1000)
        self.assertEqual(self.store.claim(1001)["transport_kind"], "alert")

    def test_live_410_never_disables_alert_token(self):
        self.put(live_event())
        self.store.replace(INSTALLATION, SECRET, snapshot([event(1001)]), 999)
        apns = FakeAPNs([410, 200])
        worker = server.Worker(self.store, apns, lambda: 1001)
        worker.step()
        self.assertEqual(self.store.db.execute("SELECT token FROM installations").fetchone()[0], TOKEN)
        worker.step()
        self.assertEqual([value["transport_kind"] for value in apns.sent], ["liveactivity", "alert"])
        self.assertEqual(apns.sent[0]["token"], "d" * 64)

    def test_alert_410_does_not_disable_activity_token_or_idle_deadline(self):
        self.store.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
        self.put(live_event(1001))
        first = self.store.claim(1000)
        self.store.finish(first, 410, 1000)
        self.assertEqual(self.store.next_deadline(), 1001)
        second = self.store.claim(1001)
        self.assertEqual(second["transport_kind"], "liveactivity")
        self.assertTrue(self.store.current(second))

    def test_superseded_claim_and_revocation_cannot_finish_new_version(self):
        self.put(live_event())
        first = self.store.claim(1000)
        self.put(live_event(1002), 2, 1000)
        self.assertFalse(self.store.current(first))
        self.store.finish(first, 410, 1000)
        second = self.store.claim(1002)
        self.assertTrue(self.store.current(second))
        self.store.revoke(INSTALLATION, SECRET, 1002)
        self.assertFalse(self.store.current(second))
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM events").fetchone()[0], 0)

    def test_retry_and_late_registration_use_existing_bounded_worker(self):
        self.put(live_event(), now=1026)
        self.assertIsNone(self.store.claim(1026))
        self.assertEqual(self.store.db.execute("SELECT state FROM events").fetchone()[0], "expired")
        self.put(live_event(2000), 2, 1999)
        apns = FakeAPNs([503] * 10)
        worker = server.Worker(self.store, apns, lambda: 2000)
        for now in [2000, 2001, 2003, 2007, 2015, 2023]:
            worker.clock = lambda now=now: now
            worker.step()
        self.assertEqual(len(apns.sent), 5)
        row = self.store.db.execute("SELECT state,activity_token,activity_state FROM events").fetchone()
        self.assertEqual(tuple(row), ("expired", "", ""))

    def test_version_immutability_idempotence_and_ack_negotiation(self):
        value = live_event()
        generation = self.store.generation
        self.put(value)
        self.assertEqual(self.store.generation, generation + 1)
        self.put(value)
        self.assertEqual(self.store.generation, generation + 1)
        self.put(value, 2)
        for replacement in [dict(value, token="e" * 64), dict(value, sessionID=str(uuid.uuid4()))]:
            with self.assertRaises(server.RequestError) as error:
                self.put(replacement, 3)
            self.assertEqual(error.exception.code, "version_reused")
        with self.assertRaises(server.RequestError) as error:
            self.put(None, 1)
        self.assertEqual(error.exception.code, "stale_revision")
        self.store.register(INSTALLATION, SECRET, dict(REGISTRATION, platform="iOS"), 1000)
        self.assertEqual(self.store.live_activity_revision(INSTALLATION, SECRET), 2)

    def test_payload_preserves_reference_dates_without_alert_or_user_text(self):
        value = live_event()
        self.put(value)
        claimed = self.store.claim(1000)
        payload = server.live_activity_payload(claimed, 1000)
        self.assertEqual(set(payload["aps"]), {"timestamp", "event", "content-state"})
        self.assertEqual(payload["aps"]["timestamp"], 1000)
        self.assertEqual(payload["aps"]["event"], "update")
        state = payload["aps"]["content-state"]
        self.assertEqual(state["plannedEndAt"], value["plannedEndAt"])
        self.assertEqual(state["updateVersion"], value["version"])
        self.assertTrue(state["isBoundaryUpdate"])
        self.assertEqual(state["remainingSeconds"], -1)
        self.assertEqual(state["updatedAt"], value["plannedEndAt"] + 1)
        self.assertEqual(state["directionName"], "")
        self.assertEqual(state["taskTitle"], "")
        self.assertLess(len(server.canonical(payload).encode()), 4000)

    def test_validation_is_strict_and_adaptive_break_only(self):
        for changes in [{"taskTitle": "Private"}, {"status": "paused"}, {"timerKind": "breakTime"},
                        {"modeRawValue": "adaptive"}, {"plannedEndAt": float("nan")},
                        {"plannedEndAt": True}, {"token": "invalid"}]:
            with self.subTest(changes=changes), self.assertRaises(server.RequestError):
                server.validate_live_activity(live_snapshot(live_event(**changes)), 999)
        revision, events, _ = server.validate_live_activity(live_snapshot(live_event(
            modeRawValue="adaptive", status="breakTime", timerKind="breakTime")), 999)
        self.assertEqual(revision, 1)
        self.assertEqual(json.loads(events[0]["activity_state"])["timerKind"], "breakTime")
        with self.assertRaises(server.RequestError):
            server.validate_events(snapshot([event(identifier=server.LIVE_ACTIVITY_IDENTIFIER)]), 999)

    def test_apns_transport_uses_activity_token_topic_and_push_type(self):
        self.put(live_event())
        claimed = self.store.claim(1000)
        apns = server.APNs()
        with patch.object(server.APNs, "ready", new_callable=PropertyMock, return_value=True), \
             patch.object(apns, "authorization", return_value="test-auth"), \
             patch.object(server.subprocess, "run", return_value=SimpleNamespace(returncode=0, stdout=b"200")) as run:
            self.assertEqual(apns.send(claimed, 1000), 200)
        config = run.call_args.kwargs["input"].decode()
        self.assertIn("apns-push-type: liveactivity", config)
        self.assertIn(apns.topic + ".push-type.liveactivity", config)
        self.assertIn("/3/device/" + "d" * 64, config)
        self.assertNotIn("/3/device/" + TOKEN, config)
        self.assertNotIn("mutable-content", config)
        self.assertNotIn("d" * 64, " ".join(run.call_args.args[0]))

    def test_additive_migration_preserves_legacy_alert_and_independent_lane(self):
        import sqlite3
        with tempfile.TemporaryDirectory() as directory:
            path = str(Path(directory) / "queue.sqlite")
            old = server.Store(path)
            old.register(INSTALLATION, SECRET, dict(REGISTRATION, platform="iOS"), 999)
            old.replace(INSTALLATION, SECRET, snapshot([event()]), 999)
            old.close()
            with closing(sqlite3.connect(path)) as legacy, legacy:
                legacy.execute("ALTER TABLE flow_alert_routes DROP COLUMN authority")
                for column in ["transport_kind", "activity_token", "activity_environment", "activity_state"]:
                    legacy.execute("ALTER TABLE events DROP COLUMN " + column)
                for column in ["live_activity_revision", "live_activity_snapshot_hash"]:
                    legacy.execute("ALTER TABLE installations DROP COLUMN " + column)
            migrated = server.Store(path)
            try:
                self.assertEqual(migrated.claim(1000)["transport_kind"], "alert")
                migrated.replace_live_activity(INSTALLATION, SECRET, live_snapshot(live_event(1001)), 1000)
                self.assertEqual(migrated.claim(1001)["transport_kind"], "liveactivity")
            finally:
                migrated.close()


class FlowModeTests(unittest.TestCase):
    def setUp(self):
        self.store = server.Store(":memory:")
        self.addCleanup(self.store.close)
        self.mac = str(uuid.uuid4())
        self.store.register(self.mac, SECRET, REGISTRATION, 990)
        self.store.register(INSTALLATION, OTHER_SECRET, dict(REGISTRATION, platform="iOS"), 990)
        self.registration = live_event(1100, channel="e" * 64, remainingSeconds=70, progress=0.2,
            runtime={"updatedAt": 990 - server.REFERENCE_DATE_OFFSET, "revision": 1, "mutationID": str(uuid.uuid4())})
        self.mode = {key: self.registration[key] for key in server.MODE_FIELDS}
        self.mode.update(modeRawValue="fiftyTen", plannedEndAt=2000 - server.REFERENCE_DATE_OFFSET,
            runtime={"updatedAt": 995 - server.REFERENCE_DATE_OFFSET, "revision": 2, "mutationID": str(uuid.uuid4())})

    def subscribe(self, registration=None, revision=1):
        self.store.replace_live_activity(INSTALLATION, OTHER_SECRET,
                                         live_snapshot(registration or self.registration, revision), 995)

    def publish(self, mode=None, now=996):
        return self.store.publish_mode(self.mac, SECRET, mode or self.mode, now)

    def schedule(self, phone, revision, mode, events):
        binding = {key: mode[key] for key in ("sessionID", "runtime", "channel")}
        self.store.replace(INSTALLATION if phone else self.mac, OTHER_SECRET if phone else SECRET,
                           dict(snapshot(events, revision), flow=binding), 996)

    def authority(self, phone, revision, events, *, mode=None, ended=None, tasks=None):
        payload = dict(snapshot(events, revision), endedFlows=ended or [], tasks=tasks or [])
        if mode:
            payload["flow"] = {key: mode[key] for key in ("sessionID", "runtime", "channel")}
        self.store.replace(INSTALLATION if phone else self.mac, OTHER_SECRET if phone else SECRET, payload, 996)

    def test_authoritative_phone_pause_blocks_mac_replay_and_resume_reaches_both(self):
        self.authority(False, 1, [event(1100)], mode=self.registration)
        self.authority(True, 1, [], mode=self.mode)
        self.authority(False, 2, [event(1100)], mode=self.registration)
        self.assertIsNone(self.store.claim(1100))
        resumed = dict(self.mode, runtime=dict(self.mode["runtime"], revision=3))
        self.authority(True, 2, [event(1200)], mode=resumed)
        self.assertCountEqual([self.store.claim(1200)["installation"] for _ in range(2)], [self.mac, INSTALLATION])

    def test_terminal_cancels_claim_and_ends_activity_despite_late_registration_and_mode(self):
        self.subscribe()
        self.authority(True, 1, [event(996)], mode=self.registration)
        claimed = self.store.claim(996)
        terminal = {k: self.mode[k] for k in ("sessionID", "runtime", "channel")}
        self.authority(False, 1, [], ended=[terminal])
        self.assertFalse(self.store.current(claimed))
        self.publish()
        for now in [996, 997]:
            end = self.store.claim(now)
            aps = server.live_activity_payload(end, now)["aps"]
            self.assertEqual(aps["event"], "end")
            self.assertLess(aps["dismissal-date"], now)
            self.assertNotIn("endActivity", aps["content-state"])
            self.store.finish(end, 200, now)
            if now == 996:
                self.subscribe(revision=2)
        self.authority(True, 2, [event(1100)], mode=self.registration)
        self.assertIsNone(self.store.claim(1100))
        self.assertIsNone(self.store.claim(2001))

    def test_terminal_activity_cannot_be_reopened_from_another_environment(self):
        self.subscribe()
        terminal = {k: self.mode[k] for k in ("sessionID", "runtime", "channel")}
        self.authority(False, 1, [], ended=[terminal])
        other = str(uuid.uuid4())
        self.store.register(other, SECRET, dict(REGISTRATION, environment="production"), 996)
        self.store.publish_mode(other, SECRET, self.mode, 997)
        end = self.store.claim(997)
        self.assertEqual(server.live_activity_payload(end, 997)["aps"]["event"], "end")
        self.assertIsNone(self.store.claim(2001))

    def test_task_cancel_ties_and_replays_are_scoped_and_newer_reopen_wins(self):
        task = event(1100, "task.reminder.example.delivery.1")
        other = event(1200, "task.reminder.other")
        route = dict(channel="1" * 64, updatedAt=980)
        self.authority(True, 1, [task, other], tasks=[dict(route, identifier=task["identifier"])])
        self.authority(False, 1, [], tasks=[route])
        for revision in [2, 3, 4]:
            stale = event(1100, "task.reminder.example.delivery." + str(revision))
            tasks = [dict(route, identifier=stale["identifier"])] if revision == 2 else []
            self.authority(True, revision, [stale, other], tasks=tasks)
            self.assertIsNone(self.store.claim(1100))
        self.assertEqual(self.store.claim(1200)["version"], other["version"])
        new = event(1300, "task.reminder.example.delivery.5")
        self.authority(True, 5, [new], tasks=[dict(route, updatedAt=990, identifier=new["identifier"])])
        self.authority(False, 2, [], tasks=[route])
        self.assertEqual(self.store.claim(1300)["version"], new["version"])

    def test_terminal_and_task_changes_rollback_with_invalid_event_version(self):
        task = event(1110, "task.reminder.example")
        route = dict(channel="1" * 64, updatedAt=980)
        focus, mac_task = event(1100), event(1120, "task.reminder.mac")
        self.authority(True, 1, [focus, task], mode=self.registration, tasks=[dict(route, identifier=task["identifier"])])
        self.authority(False, 1, [mac_task])
        terminal = {k: self.mode[k] for k in ("sessionID", "runtime", "channel")}
        with self.assertRaises(server.RequestError):
            self.authority(False, 2, [dict(mac_task, title="invalid")], ended=[terminal], tasks=[route])
        self.assertEqual(self.store.claim(1100)["version"], focus["version"])
        self.assertEqual(self.store.claim(1110)["version"], task["version"])

    def test_no_shared_capability_never_crosses_installation_and_invalid_task_binding_fails(self):
        task = event(1100, "task.reminder.example")
        self.authority(True, 1, [task])
        self.authority(False, 1, [], tasks=[dict(channel="1" * 64, updatedAt=980)])
        self.assertEqual(self.store.claim(1100)["version"], task["version"])
        for invalid in [{"channel": "1" * 64, "updatedAt": True}, {"channel": "", "updatedAt": 980},
                        {"channel": "1" * 64, "updatedAt": 980, "identifier": "flow.example"}]:
            with self.assertRaises(server.RequestError):
                self.authority(False, 2, [], tasks=[invalid])

    def test_pause_cancels_phone_alerts_and_local_versions_without_touching_tasks(self):
        focus, hour = event(1100), event(3600, "flow.focusRunningTooLong.test")
        task = event(2000, "task.reminder.test")
        self.schedule(True, 1, self.registration, [focus, hour, task])
        self.schedule(False, 1, self.mode, [])
        control = self.store.claim(996)
        self.assertEqual(control["transport_kind"], "background")
        self.assertEqual(control["installation"], INSTALLATION)
        self.assertCountEqual(json.loads(control["activity_state"]), [focus["version"], hour["version"]])
        self.store.finish(control, 200, 996)
        self.assertIsNone(self.store.claim(1100))
        self.assertEqual(self.store.claim(2000)["version"], task["version"])
        self.assertIsNone(self.store.claim(3600))

    def test_pause_precedes_phone_and_stale_replays_do_not_revive_alerts(self):
        self.schedule(False, 1, self.mode, [])
        for revision in (1, 2):
            self.schedule(True, revision, self.registration, [event(1100)])
            self.assertEqual(self.store.claim(996)["transport_kind"], "background")
            self.assertIsNone(self.store.claim(1100))

    def test_existing_phone_route_survives_temporary_channel_unavailability(self):
        focus = event(1100)
        self.schedule(True, 1, self.registration, [focus])
        self.schedule(False, 1, self.mode, [])
        recovering = {key: self.registration[key] for key in ("sessionID", "runtime")}
        task = event(1200, "task.reminder.test")
        self.store.replace(INSTALLATION, OTHER_SECRET, dict(snapshot([focus, task], 2), flow=recovering), 996)
        self.assertIsNone(self.store.claim(1100))
        self.assertEqual(self.store.claim(1200)["version"], task["version"])

    def test_resume_moves_deadline_and_uses_new_title_even_after_stale_phone_sync(self):
        original = event(1100)
        self.schedule(True, 1, self.registration, [original])
        self.schedule(False, 1, self.mode, [])
        resumed = dict(self.mode, runtime=dict(self.mode["runtime"], revision=3))
        adjusted = event(1600, "flow.focusFinished.new", title="60 minutes")
        self.schedule(False, 2, resumed, [adjusted])
        self.schedule(True, 2, self.registration, [original])
        self.assertIsNone(self.store.claim(1100))
        events = [self.store.claim(1600), self.store.claim(1600)]
        self.assertCountEqual([row["installation"] for row in events], [self.mac, INSTALLATION])
        self.assertTrue(all(row["title"] == "60 minutes" for row in events))

    def test_distinct_channels_and_newer_local_runtime_are_isolated(self):
        focus = event(1100)
        self.schedule(True, 1, self.mode, [focus])
        self.schedule(False, 1, self.registration, [])
        self.schedule(False, 2, dict(self.mode, channel="f" * 64), [])
        self.assertEqual(self.store.claim(1100)["version"], focus["version"])

    def test_silent_push_uses_standard_topic_and_low_priority(self):
        self.schedule(True, 1, self.registration, [event()])
        self.schedule(False, 1, self.mode, [])
        claimed = self.store.claim(996)
        apns = server.APNs()
        with patch.object(server.APNs, "ready", new_callable=PropertyMock, return_value=True), \
             patch.object(apns, "authorization", return_value="test-auth"), \
             patch.object(server.subprocess, "run", return_value=SimpleNamespace(returncode=0, stdout=b"200")) as run:
            self.assertEqual(apns.send(claimed, 996), 200)
        config = run.call_args.kwargs["input"].decode()
        self.assertIn("apns-push-type: background", config)
        self.assertIn("apns-priority: 5", config)
        self.assertIn("cancel_flow_versions", config)
        self.assertNotIn("mutable-content", config)

    def test_pause_freezes_activity_and_resume_moves_boundary(self):
        self.subscribe()
        self.publish(dict(self.mode, status="paused", remainingSeconds=90))
        paused = self.store.claim(996)
        state = server.live_activity_payload(paused, 996)["aps"]
        self.assertEqual(state["content-state"]["status"], "paused")
        self.assertEqual(state["content-state"]["remainingSeconds"], 90)
        self.assertNotIn("stale-date", state)
        self.store.finish(paused, 200, 996)
        self.assertIsNone(self.store.claim(1100))
        resumed = dict(self.mode, runtime=dict(self.mode["runtime"], revision=3),
                       plannedEndAt=1200 - server.REFERENCE_DATE_OFFSET)
        self.publish(resumed, 1110)
        self.store.finish(self.store.claim(1110), 200, 1110)
        self.publish(dict(self.mode, status="paused"), 1111)
        boundary = self.store.claim(1201)
        self.assertTrue(server.live_activity_payload(boundary, 1201)["aps"]["content-state"]["isBoundaryUpdate"])

    def test_missing_channel_cannot_publish_to_a_peer_or_create_a_new_subscription(self):
        focus = event(1100)
        self.schedule(True, 1, self.registration, [focus])
        unauthenticated = {key: self.mode[key] for key in ("sessionID", "runtime")}
        self.store.replace(self.mac, SECRET, dict(snapshot([], 1), flow=unauthenticated), 996)
        self.assertEqual(self.store.claim(1100)["version"], focus["version"])
        self.assertEqual(self.store.db.execute("SELECT count(*) FROM flow_alert_routes").fetchone()[0], 1)

    def test_remote_mode_replaces_boundary_and_stale_retry(self):
        self.subscribe()
        self.assertEqual(self.publish(), 2)
        pending = self.store.claim(996)
        state = server.live_activity_payload(pending, 996)["aps"]
        self.assertEqual(state["stale-date"], 2001)
        self.assertEqual(state["content-state"]["updateVersion"], self.registration["version"])
        self.assertEqual(state["content-state"]["modeRawValue"], "fiftyTen")
        self.assertEqual(state["content-state"]["runtime"], self.mode["runtime"])
        self.assertEqual(state["content-state"]["taskTitle"], "")
        self.assertFalse(state["content-state"]["isBoundaryUpdate"])
        self.store.finish(pending, 200, 996)
        self.publish()
        self.publish(dict(self.mode, runtime=self.registration["runtime"]))
        self.assertIsNone(self.store.claim(1100))
        revised = self.store.claim(2001)
        self.assertTrue(server.live_activity_payload(revised, 2001)["aps"]["content-state"]["isBoundaryUpdate"])
        self.assertEqual(revised["token"], self.registration["token"])

    def test_same_second_changes_have_ordered_apns_timestamps(self):
        self.subscribe()
        self.publish()
        first = self.store.claim(996)
        self.store.finish(first, 200, 996.1)
        self.publish(dict(self.mode, modeRawValue="sprint", runtime=dict(self.mode["runtime"], revision=3)), 996.2)
        self.publish(dict(self.mode, modeRawValue="adaptive", runtime=dict(self.mode["runtime"], revision=4)), 996.3)
        # The queued intermediate state was never delivered, but replacing it
        # must still preserve the later timestamp reserved after the first send.
        self.assertIsNone(self.store.claim(996.9))
        final = self.store.claim(997)
        self.assertEqual(server.live_activity_payload(final, 997)["aps"]["content-state"]["modeRawValue"], "adaptive")

    def test_late_registration_rotation_and_adaptive_cancellation(self):
        self.publish(dict(self.mode, modeRawValue="adaptive"))
        self.subscribe()
        pending = self.store.claim(996)
        self.assertNotIn("stale-date", server.live_activity_payload(pending, 996)["aps"])
        self.subscribe(dict(self.registration, token="f"*64, version=str(uuid.uuid4())), revision=2)
        self.assertFalse(self.store.current(pending))
        rotated = self.store.claim(997)
        self.assertEqual(rotated["token"], "f"*64)
        self.store.finish(rotated, 200, 997)
        self.assertIsNone(self.store.claim(4000))
        self.store.replace_live_activity(INSTALLATION, OTHER_SECRET, live_snapshot(None, 3), 997)
        self.assertIsNone(self.store.db.execute("SELECT 1 FROM flow_channels WHERE receiver=1").fetchone())

    def test_wrong_channel_and_session_cannot_reach_activity(self):
        self.subscribe()
        self.publish(dict(self.mode, channel="f"*64))
        self.assertIsNone(self.store.claim(996))
        higher = dict(self.mode["runtime"], revision=3)
        self.publish(dict(self.mode, sessionID=str(uuid.uuid4()), runtime=higher))
        self.assertIsNone(self.store.claim(996))
        with self.assertRaises(server.RequestError):
            self.store.publish_mode(INSTALLATION, OTHER_SECRET, self.mode, 996)
        with self.assertRaises(server.RequestError):
            self.store.publish_mode(self.mac, OTHER_SECRET, self.mode, 996)
        with self.assertRaises(server.RequestError):
            self.publish(dict(self.mode, taskTitle="private"))
        with self.assertRaises(server.RequestError):
            self.publish(dict(self.mode, channel=self.mode["sessionID"]))
        self.store.revoke(INSTALLATION, OTHER_SECRET, 999)
        self.assertIsNone(self.store.claim(2000))

    def test_local_newer_snapshot_does_not_regress_to_remote_mode(self):
        self.publish()
        newer = dict(self.mode["runtime"], revision=3)
        self.subscribe(dict(self.registration, runtime=newer))
        self.assertIsNone(self.store.claim(1000))
        due = self.store.claim(1100)
        self.assertEqual(server.live_activity_payload(due, 1100)["aps"]["content-state"]["runtime"], newer)


class HTTPTests(unittest.TestCase):
    def setUp(self):
        self.store = server.Store(":memory:")
        self.apns = FakeAPNs(ready=False)
        self.path = "/v1/installations/" + INSTALLATION
        self.offline_http = os.environ.get("THRUFLOW_HTTP_TEST_TRANSPORT") == "memory"
        if self.offline_http:
            return
        self.http = server.Server(("127.0.0.1", 0), self.store, self.apns)
        self.thread = threading.Thread(target=lambda: self.http.serve_forever(poll_interval=0.01), daemon=True)
        self.thread.start()

    def tearDown(self):
        if self.offline_http:
            self.store.close()
            return
        self.http.shutdown()
        self.thread.join(timeout=2)
        self.http.server_close()
        self.store.close()

    def request(self, method, path, payload=None, secret=SECRET, raw=None):
        data = raw if raw is not None else json.dumps(payload).encode() if payload is not None else None
        if self.offline_http:
            class MemorySocket:
                def __init__(self, incoming):
                    self.incoming, self.outgoing = incoming, bytearray()
                def makefile(self, mode, *args):
                    return io.BytesIO(self.incoming)
                def settimeout(self, timeout):
                    pass
                def sendall(self, data):
                    self.outgoing.extend(data)
            headers = f"{method} {path} HTTP/1.0\r\nAuthorization: Bearer {secret}\r\nContent-Type: application/json\r\n"
            if data is not None or method == "PUT":
                headers += f"Content-Length: {len(data or b'')}\r\n"
            wire = MemorySocket(headers.encode() + b"\r\n" + (data or b""))
            server.Handler(wire, ("127.0.0.1", 0), SimpleNamespace(store=self.store, apns=self.apns))
            response = http.client.HTTPResponse(MemorySocket(bytes(wire.outgoing)))
            response.begin()
            return response.status, json.loads(response.read())
        conn = http.client.HTTPConnection("127.0.0.1", self.http.server_port, timeout=3)
        conn.request(method, path, body=data, headers={"Authorization": "Bearer " + secret, "Content-Type": "application/json"})
        response = conn.getresponse()
        result = response.status, json.loads(response.read())
        conn.close()
        return result

    def test_provider_outage_accepts_authoritative_schedules_only(self):
        self.assertEqual(self.request("GET", "/health"), (200, {"ready": False}))
        self.assertEqual(self.request("PUT", self.path, REGISTRATION), (200, {"ready": False, "revision": 0, "flowModeSupported": True, "flowAlertsSupported": True, "serverAuthoritySupported": True, "liveActivitySupported": False, "liveActivityReady": False, "liveActivityRevision": 0}))
        status, body = self.request("PUT", self.path + "/schedule", snapshot([]))
        self.assertEqual((status, body["error"]), (503, "provider_unavailable"))
        self.assertIsNone(self.store.db.execute("SELECT revision FROM installations").fetchone()[0])
        self.assertEqual(self.request("PUT", self.path + "/schedule", dict(snapshot([]), tasks=[], endedFlows=[]))[0], 200)

    def test_authentication_precedes_readiness_and_cannot_replace_registration(self):
        self.request("PUT", self.path, REGISTRATION)
        for path, payload in [(self.path, REGISTRATION), (self.path + "/schedule", snapshot([]))]:
            self.assertEqual(self.request("PUT", path, payload, secret=OTHER_SECRET)[0], 401)
        self.assertEqual(self.request("PUT", self.path + "/schedule", snapshot([]), secret="short")[0], 401)

    def test_validated_snapshot_ack_revision_idempotence_and_cancel(self):
        self.apns.ready = True
        self.assertEqual(self.request("PUT", self.path, REGISTRATION), (200, {"ready": True, "revision": 0, "flowModeSupported": True, "flowAlertsSupported": True, "serverAuthoritySupported": True, "liveActivitySupported": False, "liveActivityReady": False, "liveActivityRevision": 0}))
        value = snapshot([event(fire_at=time.time() + 10)])
        self.assertEqual(self.request("PUT", self.path + "/schedule", value), (200, {"accepted": True, "revision": 1}))
        self.assertEqual(self.request("PUT", self.path + "/schedule", value)[0], 200)
        self.assertEqual(self.request("PUT", self.path + "/schedule", snapshot([]))[0], 409)
        self.assertEqual(self.request("PUT", self.path + "/schedule", snapshot([], 2))[0], 200)
        self.assertEqual(self.store.db.execute("SELECT state FROM events").fetchone()[0], "cancelled")
        self.assertEqual(self.request("PUT", self.path, REGISTRATION), (200, {"ready": True, "revision": 2, "flowModeSupported": True, "flowAlertsSupported": True, "serverAuthoritySupported": True, "liveActivitySupported": False, "liveActivityReady": False, "liveActivityRevision": 0}))

    def test_delete_revokes_existing_and_pre_enrollment_identity_without_readiness(self):
        self.request("PUT", self.path, REGISTRATION)
        self.assertEqual(self.request("DELETE", self.path, secret=OTHER_SECRET)[0], 401)
        self.assertEqual(self.request("DELETE", self.path), (200, {"revoked": True}))
        self.assertEqual(self.request("DELETE", self.path), (200, {"revoked": True}))
        self.assertEqual(self.request("PUT", self.path, REGISTRATION)[0], 410)
        other = "/v1/installations/" + str(uuid.uuid4())
        self.assertEqual(self.request("DELETE", other)[0], 200)
        self.assertEqual(self.request("PUT", other, REGISTRATION)[0], 410)
        self.assertEqual(self.request("DELETE", self.path + "/schedule")[0], 404)
        self.assertEqual(self.request("DELETE", self.path + "?debug=1")[0], 404)
        self.assertEqual(self.request("DELETE", self.path, raw=b"x")[0], 400)

    def test_live_activity_endpoint_negotiates_separate_revision_and_null_cancel(self):
        self.apns.ready = True
        self.request("PUT", self.path, dict(REGISTRATION, platform="iOS"))
        value = live_snapshot(live_event())
        self.assertEqual(self.request("PUT", self.path + "/live-activity", value),
                         (200, {"accepted": True, "revision": 1}))
        status, enrolled = self.request("PUT", self.path, dict(REGISTRATION, platform="iOS"))
        self.assertEqual(status, 200)
        self.assertEqual(enrolled["revision"], 0)
        self.assertTrue(enrolled["liveActivitySupported"])
        self.assertTrue(enrolled["liveActivityReady"])
        self.assertEqual(enrolled["liveActivityRevision"], 1)
        self.apns.ready = False
        _, unavailable = self.request("PUT", self.path, dict(REGISTRATION, platform="iOS"))
        self.assertTrue(unavailable["liveActivitySupported"])
        self.assertFalse(unavailable["liveActivityReady"])
        self.assertEqual(self.request("PUT", self.path + "/live-activity", live_snapshot(None, 2))[0], 200)
        self.apns.ready = True
        self.assertEqual(self.request("PUT", self.path + "/live-activity", value)[0], 409)
        self.assertEqual(self.request("PUT", self.path + "/live-activity", value, secret=OTHER_SECRET)[0], 401)

    def test_malformed_json_unicode_size_and_route_are_bounded(self):
        self.assertEqual(self.request("PUT", self.path, raw=b"{broken")[0], 400)
        self.assertEqual(self.request("PUT", self.path, raw=b"x" * (server.MAX_BODY + 1))[0], 413)
        self.assertEqual(self.request("PUT", self.path + "?debug=1", REGISTRATION)[0], 404)
        self.assertEqual(self.request("GET", "/v1/installations/anything")[0], 404)
        self.apns.ready = True
        self.request("PUT", self.path, REGISTRATION)
        invalid = snapshot([event(title="\ud800")])
        self.assertEqual(self.request("PUT", self.path + "/schedule", invalid)[0], 400)


if __name__ == "__main__":
    unittest.main()
