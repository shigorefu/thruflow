"""APNs scheduler for devices using server notifications."""
from __future__ import annotations

import base64
import fcntl
import hashlib
import hmac
import json
import logging
import math
import os
import signal
from pathlib import Path
import re
import sqlite3
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit
import uuid

MAX_BODY = 262_144
MAX_EVENTS = 64
MAX_HORIZON = 366 * 86400
REFERENCE_DATE_OFFSET = 978307200
LIVE_ACTIVITY_IDENTIFIER = "liveactivity.boundary"
RETRY_WINDOW = 25
MAX_ATTEMPTS = 5
IDENTIFIER = re.compile(r"[A-Za-z0-9._:-]{1,200}\Z")
SECRET = re.compile(r"[0-9a-fA-F]{64}\Z")
TOKEN = re.compile(r"[0-9a-fA-F]{32,512}\Z")
PATH = re.compile(r"/v1/installations/([^/]+)(/schedule|/live-activity|/flow-mode)?\Z")
LOG = logging.getLogger("thruflow.notifications")


class RequestError(Exception):
    def __init__(self, status: int, code: str):
        self.status, self.code = status, code


def canonical(value: object) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False)


def checked_uuid(value: object) -> str:
    if not isinstance(value, str) or len(value) != 36:
        raise RequestError(400, "invalid_uuid")
    try:
        uuid.UUID(value)
    except ValueError:
        raise RequestError(400, "invalid_uuid") from None
    return value


def validate_events(payload: object, now: float) -> tuple[int, list[dict], str]:
    if not isinstance(payload, dict) or set(payload) != {"revision", "events"}:
        raise RequestError(400, "invalid_snapshot")
    revision = payload["revision"]
    events = payload["events"]
    if type(revision) is not int or not 0 <= revision <= 2**63 - 1:
        raise RequestError(400, "invalid_revision")
    if not isinstance(events, list) or len(events) > MAX_EVENTS:
        raise RequestError(400, "invalid_events")
    result, identifiers = [], set()
    for event in events:
        if not isinstance(event, dict) or set(event) != {"identifier", "version", "fireAt", "title", "body", "badge"}:
            raise RequestError(400, "invalid_event")
        identifier = event["identifier"]
        if not isinstance(identifier, str) or not IDENTIFIER.fullmatch(identifier) or identifier in identifiers or identifier.startswith(("liveactivity.", "control.")):
            raise RequestError(400, "invalid_identifier")
        identifiers.add(identifier)
        checked_uuid(event["version"])
        fire_at = event["fireAt"]
        if type(fire_at) not in (int, float) or not math.isfinite(fire_at) or not 0 <= fire_at <= now + MAX_HORIZON:
            raise RequestError(400, "invalid_fire_date")
        if not isinstance(event["title"], str) or len(event["title"].encode()) > 1024:
            raise RequestError(400, "invalid_title")
        if not isinstance(event["body"], str) or len(event["body"].encode()) > 2048:
            raise RequestError(400, "invalid_body")
        if type(event["badge"]) is not int or event["badge"] not in (0, 1):
            raise RequestError(400, "invalid_badge")
        # Stay below APNs's 4 KiB alert payload ceiling including metadata.
        if len(canonical(apns_payload(event)).encode()) > 4000:
            raise RequestError(400, "payload_too_large")
        result.append(dict(event))
    result.sort(key=lambda event: event["identifier"])
    digest = hashlib.sha256(canonical(result).encode()).hexdigest()
    return revision, result, digest


def apns_payload(event: dict) -> dict:
    aps = {"alert": {"title": event["title"], "body": event["body"]},
           "sound": "default", "mutable-content": 1, "content-available": 1}
    if event["badge"]:
        aps["badge"] = event["badge"]
    return {
        "aps": aps,
        "local_identifier": event["identifier"], "event_version": event["version"],
        "fire_at": event["fireAt"],
    }


MODE_FIELDS = {"channel", "sessionID", "runtime", "modeRawValue", "status", "timerKind",
               "timerStartedAt", "plannedEndAt", "remainingSeconds", "progress"}
REGISTER_FIELDS = {"activityID", "token", "environment", "version"}
MODE_IDENTIFIER = "liveactivity.mode"


def runtime_order(runtime: dict) -> tuple:
    return runtime["updatedAt"], runtime["revision"], runtime["mutationID"].upper()


def validate_binding(value: object, now: float, *, recovering=False) -> dict:
    fields = {"channel", "sessionID", "runtime"}
    if recovering and isinstance(value, dict) and "channel" not in value:
        fields.remove("channel")
    if not isinstance(value, dict) or set(value) != fields:
        raise RequestError(400, "invalid_mode_update")
    runtime = value["runtime"]
    if not isinstance(runtime, dict) or set(runtime) != {"updatedAt", "revision", "mutationID"}:
        raise RequestError(400, "invalid_runtime_version")
    checked_uuid(runtime["mutationID"])
    checked_uuid(value["sessionID"])
    channel = None
    if "channel" in value:
        if not isinstance(value["channel"], str) or not re.fullmatch("[0-9a-f]{64}", value["channel"]):
            raise RequestError(400, "invalid_channel")
        channel = Store.secret_hash(value["channel"])
    if type(runtime["revision"]) is not int or not 0 <= runtime["revision"] <= 2**63 - 1:
        raise RequestError(400, "invalid_runtime_version")
    date = runtime["updatedAt"]
    if type(date) not in (float, int) or not math.isfinite(date) or not 0 <= date + REFERENCE_DATE_OFFSET <= now + MAX_HORIZON:
        raise RequestError(400, "invalid_date")
    return dict(value, channel=channel, sessionID=value["sessionID"].lower())


def validate_tasks(tasks, events, now):
    if not isinstance(tasks, list) or len(tasks) > MAX_EVENTS:
        raise RequestError(400, "invalid_tasks")
    identifiers = {event["identifier"] for event in events if event["identifier"].startswith("task.reminder.")}
    channels = set()
    result = []
    for item in tasks:
        if not isinstance(item, dict) or set(item) not in ({"channel", "updatedAt"}, {"channel", "updatedAt", "identifier"}):
            raise RequestError(400, "invalid_task")
        channel, stamp = item["channel"], item["updatedAt"]
        if not isinstance(channel, str) or not re.fullmatch("[0-9a-f]{64}", channel) or channel in channels:
            raise RequestError(400, "invalid_channel")
        channels.add(channel)
        if type(stamp) not in (float, int) or not 0 <= stamp <= now + MAX_HORIZON:
            raise RequestError(400, "invalid_date")
        if "identifier" in item:
            identifier = item["identifier"]
            if not isinstance(identifier, str) or identifier not in identifiers:
                raise RequestError(400, "invalid_task_identifier")
            identifiers.remove(identifier)
        result.append(dict(item, channel=Store.secret_hash(channel)))
    return sorted(result, key=lambda item: item["channel"])


def validate_mode(value: object, now: float) -> dict:
    if not isinstance(value, dict) or set(value) != MODE_FIELDS:
        raise RequestError(400, "invalid_mode_update")
    binding = validate_binding({key: value[key] for key in ("channel", "sessionID", "runtime")}, now)
    for date in (value["timerStartedAt"], value["plannedEndAt"]):
        if type(date) not in (float, int) or not math.isfinite(date) or not 0 <= date + REFERENCE_DATE_OFFSET <= now + MAX_HORIZON:
            raise RequestError(400, "invalid_date")
    if value["plannedEndAt"] < value["timerStartedAt"]:
        raise RequestError(400, "invalid_interval")
    if (value["modeRawValue"] not in ("sprint", "twentyFiveFive", "fiftyTen", "adaptive")
            or value["timerKind"] not in ("focus", "breakTime")
            or value["status"] not in ("paused", value["timerKind"])):
        raise RequestError(400, "invalid_mode")
    if (type(value["remainingSeconds"]) is not int or abs(value["remainingSeconds"]) > 2**53
            or type(value["progress"]) not in (float, int) or not 0 <= value["progress"] <= 1):
        raise RequestError(400, "invalid_progress")
    return dict(value, **binding)


def has_boundary(value: dict) -> bool:
    return value["status"] != "paused" and (value["timerKind"] == "breakTime" or value["modeRawValue"] != "adaptive")


def remote_event(registration: dict, mode: dict, now: float, boundary: bool) -> dict:
    fire = mode["plannedEndAt"] + REFERENCE_DATE_OFFSET + 1 if boundary else now
    state = {key: mode[key] for key in ("modeRawValue", "status", "timerKind", "timerStartedAt", "plannedEndAt",
                                         "remainingSeconds", "progress", "runtime")}
    state.update(taskEmoji="", taskTitle="", directionEmoji="", directionName="", directionColorHex="#007AFF",
                 modeName="", updatedAt=fire - REFERENCE_DATE_OFFSET, updateVersion=registration["version"],
                 isRemoteModeUpdate=True, isBoundaryUpdate=boundary)
    if boundary:
        state.update(remainingSeconds=-1, progress=1.0)
    return {"identifier": LIVE_ACTIVITY_IDENTIFIER if boundary else MODE_IDENTIFIER,
            "version": str(uuid.uuid4()), "fireAt": fire, "title": "", "body": "", "badge": 0,
            "activity_token": registration["token"].lower(), "activity_environment": registration["environment"],
            "activity_state": canonical(state)}


def validate_live_activity(payload: object, now: float) -> tuple[int, list[dict], str]:
    if not isinstance(payload, dict) or set(payload) != {"revision", "event"}:
        raise RequestError(400, "invalid_snapshot")
    revision, value = payload["revision"], payload["event"]
    if type(revision) is not int or not 0 <= revision <= 2**63 - 1:
        raise RequestError(400, "invalid_revision")
    events = []
    if value is not None:
        keys = {"activityID", "token", "environment", "sessionID", "version", "modeRawValue",
                "status", "timerKind", "timerStartedAt", "plannedEndAt"}
        extended = isinstance(value, dict) and set(value) == MODE_FIELDS | REGISTER_FIELDS
        if not isinstance(value, dict) or (not extended and set(value) != keys):
            raise RequestError(400, "invalid_live_activity")
        if not isinstance(value["activityID"], str) or not IDENTIFIER.fullmatch(value["activityID"]):
            raise RequestError(400, "invalid_activity_id")
        checked_uuid(value["sessionID"])
        checked_uuid(value["version"])
        if not isinstance(value["token"], str) or not TOKEN.fullmatch(value["token"]):
            raise RequestError(400, "invalid_token")
        if value["environment"] not in ("sandbox", "production"):
            raise RequestError(400, "invalid_environment")
        if extended:
            mode = validate_mode({k: value[k] for k in MODE_FIELDS}, now)
            if has_boundary(mode):
                events.append(remote_event(value, mode, now, True))
            return revision, events, hashlib.sha256(canonical(value).encode()).hexdigest()
        mode = value["modeRawValue"]
        if mode not in ("sprint", "twentyFiveFive", "fiftyTen", "adaptive") or (mode == "adaptive" and value["status"] != "breakTime"):
            raise RequestError(400, "invalid_mode")
        if value["status"] not in ("focus", "breakTime") or value["timerKind"] != value["status"]:
            raise RequestError(400, "invalid_timer_kind")
        start, end = value["timerStartedAt"], value["plannedEndAt"]
        if any(type(date) not in (int, float) or not math.isfinite(date) for date in (start, end)):
            raise RequestError(400, "invalid_fire_date")
        fire_at = end + REFERENCE_DATE_OFFSET + 1
        if not 0 <= start + REFERENCE_DATE_OFFSET < end + REFERENCE_DATE_OFFSET <= now + MAX_HORIZON:
            raise RequestError(400, "invalid_fire_date")
        # All presentation text remains on device. Only fixed generic placeholders leave the server.
        state = {"taskEmoji": "", "taskTitle": "", "directionEmoji": "", "directionName": "",
                 "directionColorHex": "#007AFF", "modeRawValue": value["modeRawValue"], "modeName": "",
                 "status": value["status"], "timerKind": value["timerKind"],
                 "timerStartedAt": start, "plannedEndAt": end, "remainingSeconds": -1,
                 "progress": 1.0, "updatedAt": end + 1,
                 "updateVersion": value["version"], "isBoundaryUpdate": True}
        events = [{"identifier": LIVE_ACTIVITY_IDENTIFIER, "version": value["version"],
                   "fireAt": fire_at, "title": "", "body": "", "badge": 0,
                   "activity_token": value["token"].lower(), "activity_environment": value["environment"],
                   "activity_state": canonical(state),
                   "source_hash": hashlib.sha256(canonical(value).encode()).hexdigest()}]
    return revision, events, hashlib.sha256(canonical(payload["event"]).encode()).hexdigest()


def live_activity_payload(event: dict, now: float) -> dict:
    state = json.loads(event["activity_state"])
    aps = {"timestamp": int(now), "event": "update", "content-state": state}
    if state.pop("endActivity", False):
        aps.update(event="end", **{"dismissal-date": int(now) - 1})
        return {"aps": aps}
    if state.get("isRemoteModeUpdate") and not state["isBoundaryUpdate"] and has_boundary(state):
        aps["stale-date"] = math.ceil(state["plannedEndAt"] + REFERENCE_DATE_OFFSET + 1)
    return {"aps": aps}


class Store:
    """One locked SQLite connection; transactions never span the APNs request."""
    def __init__(self, path: str, enrollment_limit: int = 10_000):
        self.lock = threading.RLock()
        self.changed = threading.Condition(self.lock)
        self.generation = 0
        self.enrollment_limit = enrollment_limit
        # In-process wakeups require one service owner per persistent database.
        # Fail before startup recovery could reset another owner's sending rows.
        self.owner_file = None
        if path != ":memory:":
            self.owner_file = open(str(Path(path).resolve()) + ".owner", "a+b")
            try:
                fcntl.flock(self.owner_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except OSError:
                self.owner_file.close()
                raise RuntimeError("Notification database already has a service owner") from None
        try:
            self.db = sqlite3.connect(path, check_same_thread=False, isolation_level=None)
            self.db.row_factory = sqlite3.Row
            self.db.executescript("""
                PRAGMA journal_mode=WAL;
                PRAGMA synchronous=FULL;
                PRAGMA foreign_keys=ON;
                PRAGMA busy_timeout=5000;
                CREATE TABLE IF NOT EXISTS installations (
                    id TEXT PRIMARY KEY, secret_hash TEXT NOT NULL, token TEXT NOT NULL,
                    environment TEXT NOT NULL, platform TEXT NOT NULL,
                    revision INTEGER, snapshot_hash TEXT, updated REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS revoked_installations (
                    id TEXT PRIMARY KEY, secret_hash TEXT NOT NULL, revoked_at REAL NOT NULL
                );
                CREATE TABLE IF NOT EXISTS flow_channels (
                    installation TEXT PRIMARY KEY REFERENCES installations(id) ON DELETE CASCADE,
                    channel TEXT NOT NULL, session TEXT NOT NULL, receiver INTEGER NOT NULL,
                    payload TEXT NOT NULL, updated REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS flow_channel_members ON flow_channels(channel,session,receiver);
                CREATE TABLE IF NOT EXISTS flow_alert_routes (
                    installation TEXT PRIMARY KEY REFERENCES installations(id) ON DELETE CASCADE,
                    channel TEXT NOT NULL, session TEXT NOT NULL, runtime TEXT NOT NULL,
                    local_versions TEXT NOT NULL, updated REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS flow_alert_members ON flow_alert_routes(channel,session);
                CREATE TABLE IF NOT EXISTS ended_flows (
                    environment TEXT NOT NULL, channel TEXT NOT NULL, session TEXT NOT NULL, updated REAL NOT NULL,
                    PRIMARY KEY(environment, channel, session)
                );
                CREATE TABLE IF NOT EXISTS task_versions (
                    environment TEXT NOT NULL, channel TEXT NOT NULL, stamp REAL NOT NULL, cancelled INTEGER NOT NULL,
                    updated REAL NOT NULL, PRIMARY KEY(environment, channel)
                );
                CREATE TABLE IF NOT EXISTS task_routes (
                    installation TEXT NOT NULL REFERENCES installations(id) ON DELETE CASCADE,
                    channel TEXT NOT NULL, identifier TEXT NOT NULL, PRIMARY KEY(installation,channel)
                );
                CREATE INDEX IF NOT EXISTS task_members ON task_routes(channel);
                CREATE TABLE IF NOT EXISTS events (
                    installation TEXT NOT NULL REFERENCES installations(id) ON DELETE CASCADE,
                    identifier TEXT NOT NULL, version TEXT NOT NULL, revision INTEGER NOT NULL,
                    fire_at REAL NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL, badge INTEGER NOT NULL, payload_hash TEXT NOT NULL,
                    state TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
                    next_attempt REAL NOT NULL, updated REAL NOT NULL,
                    PRIMARY KEY (installation, identifier)
                );
                CREATE INDEX IF NOT EXISTS events_due ON events(state, next_attempt);
            """)
            # Additive migration preserves existing alert queues and installation capabilities.
            for table, columns in {
                "flow_alert_routes": {"authority": "INTEGER NOT NULL DEFAULT 0"},
                "installations": {"live_activity_revision": "INTEGER", "live_activity_snapshot_hash": "TEXT"},
                "events": {"transport_kind": "TEXT NOT NULL DEFAULT 'alert'", "activity_token": "TEXT NOT NULL DEFAULT ''",
                           "activity_environment": "TEXT NOT NULL DEFAULT ''", "activity_state": "TEXT NOT NULL DEFAULT ''"}
            }.items():
                existing = {row[1] for row in self.db.execute(f"PRAGMA table_info({table})")}
                for name, definition in columns.items():
                    if name not in existing:
                        self.db.execute(f"ALTER TABLE {table} ADD COLUMN {name} {definition}")
            # A process may have stopped after sending. Retrying is at-least-once;
            # event versions and APNs collapse IDs narrow duplicates, not guarantee absence.
            self.db.execute("UPDATE events SET state='queued' WHERE state='sending'")
        except BaseException:
            if hasattr(self, "db"):
                self.db.close()
            if self.owner_file is not None:
                self.owner_file.close()
            raise

    def close(self) -> None:
        with self.lock:
            self.db.close()
            if self.owner_file is not None:
                self.owner_file.close()
                self.owner_file = None

    def wake(self) -> None:
        with self.changed:
            self.generation += 1
            self.changed.notify_all()

    def wait(self, generation: int, stopped: threading.Event, timeout: float) -> None:
        with self.changed:
            if self.generation == generation and not stopped.is_set():
                self.changed.wait(timeout=max(0, timeout))

    def next_deadline(self) -> float | None:
        with self.lock:
            row = self.db.execute("""SELECT
                min(CASE WHEN (transport_kind='liveactivity' AND activity_token!='') OR (transport_kind!='liveactivity' AND token!='') THEN next_attempt END), min(fire_at)
                FROM events JOIN installations ON events.installation=installations.id
                WHERE state='queued'""").fetchone()
            deadlines = []
            if row[0] is not None:
                deadlines.append(row[0])
            if row[1] is not None:
                # Expiration is strictly after the inclusive delivery window.
                deadlines.append(math.nextafter(row[1] + RETRY_WINDOW, math.inf))
            return min(deadlines) if deadlines else None

    @staticmethod
    def secret_hash(secret: str) -> str:
        return hashlib.sha256(secret.encode("ascii")).hexdigest()

    def authenticate(self, installation: str, secret: str) -> sqlite3.Row:
        row = self.db.execute("SELECT * FROM installations WHERE id=?", (installation,)).fetchone()
        digest = self.secret_hash(secret)
        # Do a constant-time digest comparison even for an unknown installation.
        matches = hmac.compare_digest(row["secret_hash"] if row else "0" * 64, digest)
        if row is None or not matches:
            raise RequestError(401, "unauthorized")
        return row

    def register(self, installation: str, secret: str, payload: object, now: float) -> None:
        if not isinstance(payload, dict) or set(payload) != {"token", "environment", "platform"}:
            raise RequestError(400, "invalid_registration")
        token, environment, platform = payload["token"], payload["environment"], payload["platform"]
        if not isinstance(token, str) or not TOKEN.fullmatch(token):
            raise RequestError(400, "invalid_token")
        if environment not in ("sandbox", "production") or platform not in ("macOS", "iOS"):
            raise RequestError(400, "invalid_registration")
        with self.lock:
            self.db.execute("BEGIN IMMEDIATE")
            try:
                revoked = self.db.execute("SELECT secret_hash FROM revoked_installations WHERE id=?", (installation,)).fetchone()
                if revoked is not None:
                    matches = hmac.compare_digest(revoked["secret_hash"], self.secret_hash(secret))
                    raise RequestError(410 if matches else 401, "revoked" if matches else "unauthorized")
                row = self.db.execute("SELECT * FROM installations WHERE id=?", (installation,)).fetchone()
                if row is not None:
                    self.authenticate(installation, secret)
                    self.db.execute("UPDATE installations SET token=?,environment=?,platform=?,updated=? WHERE id=?",
                                    (token.lower(), environment, platform, now, installation))
                    if row["token"] != token.lower() or row["environment"] != environment:
                        self.db.execute("UPDATE events SET state='queued' WHERE installation=? AND transport_kind!='liveactivity' AND state='sending'", (installation,))
                else:
                    count = self.db.execute("SELECT (SELECT count(*) FROM installations) + (SELECT count(*) FROM revoked_installations)").fetchone()[0]
                    if count >= self.enrollment_limit:
                        raise RequestError(503, "enrollment_full")
                    self.db.execute("INSERT INTO installations(id,secret_hash,token,environment,platform,updated) VALUES(?,?,?,?,?,?)",
                                    (installation, self.secret_hash(secret), token.lower(), environment, platform, now))
                self.db.execute("COMMIT")
                self.wake()
            except BaseException:
                self.db.execute("ROLLBACK")
                raise

    def revoke(self, installation: str, secret: str, now: float) -> None:
        """Erase private scheduling data and retain a bounded capability tombstone.

        A DELETE racing first enrollment must tombstone an as-yet unknown ID;
        otherwise that already in-flight PUT could recreate the revoked device.
        """
        with self.lock:
            self.db.execute("BEGIN IMMEDIATE")
            try:
                row = self.db.execute("SELECT * FROM installations WHERE id=?", (installation,)).fetchone()
                revoked = self.db.execute("SELECT secret_hash FROM revoked_installations WHERE id=?", (installation,)).fetchone()
                if row is not None:
                    self.authenticate(installation, secret)
                elif revoked is not None:
                    if not hmac.compare_digest(revoked["secret_hash"], self.secret_hash(secret)):
                        raise RequestError(401, "unauthorized")
                else:
                    count = self.db.execute("SELECT (SELECT count(*) FROM installations) + (SELECT count(*) FROM revoked_installations)").fetchone()[0]
                    if count >= self.enrollment_limit:
                        raise RequestError(503, "revocation_full")
                self.db.execute("INSERT INTO revoked_installations(id,secret_hash,revoked_at) VALUES(?,?,?) ON CONFLICT(id) DO NOTHING",
                                (installation, self.secret_hash(secret), now))
                self.db.execute("DELETE FROM installations WHERE id=?", (installation,))
                self.db.execute("COMMIT")
                self.wake()
            except BaseException:
                self.db.execute("ROLLBACK")
                raise

    def replace(self, installation: str, secret: str, payload: object, now: float) -> int:
        binding = None
        authority = isinstance(payload, dict) and ("tasks" in payload or "endedFlows" in payload)
        tasks, ended = [], []
        if authority:
            payload = payload.copy()
            tasks = payload.pop("tasks", [])
            ended = payload.pop("endedFlows", [])
            if not isinstance(ended, list) or len(ended) > MAX_EVENTS:
                raise RequestError(400, "invalid_ended_flows")
            ended = [validate_binding(item, now) for item in ended]
        if isinstance(payload, dict) and "flow" in payload:
            payload = payload.copy()
            binding = validate_binding(payload.pop("flow"), now, recovering=True)
        revision, events, digest = validate_events(payload, now)
        if binding:
            if sum(event["identifier"].startswith("flow.") for event in events) > 4:
                raise RequestError(400, "invalid_flow_count")
            digest = hashlib.sha256(canonical([digest, binding]).encode()).hexdigest()
        if authority:
            tasks = validate_tasks(tasks, events, now)
            digest = hashlib.sha256(canonical([digest, tasks, ended]).encode()).hexdigest()
        return self._replace_queue(installation, secret, revision, events, digest, now, "alert", binding,
                                   authority=authority, tasks=tasks, ended=ended)

    def replace_live_activity(self, installation: str, secret: str, payload: object, now: float) -> int:
        revision, events, digest = validate_live_activity(payload, now)
        registration = payload["event"]
        if registration and "channel" in registration:
            mode = validate_mode({key: registration[key] for key in MODE_FIELDS}, now)
            registration = dict(mode, **{key: registration[key] for key in REGISTER_FIELDS})
        else:
            registration = None
        return self._replace_queue(installation, secret, revision, events, digest, now, "liveactivity", registration)

    def _replace_queue(self, installation: str, secret: str, revision: int, events: list[dict],
                       digest: str, now: float, kind: str, registration: dict | None = None, *,
                       authority=False, tasks=(), ended=()) -> int:
        revision_key = "revision" if kind == "alert" else "live_activity_revision"
        hash_key = "snapshot_hash" if kind == "alert" else "live_activity_snapshot_hash"
        with self.lock:
            self.db.execute("BEGIN IMMEDIATE")
            try:
                row = self.authenticate(installation, secret)
                if kind == "liveactivity" and row["platform"] != "iOS":
                    raise RequestError(400, "invalid_platform")
                if row[revision_key] is not None and revision <= row[revision_key]:
                    if revision == row[revision_key] and hmac.compare_digest(row[hash_key], digest):
                        self.db.execute("COMMIT")
                        return revision
                    raise RequestError(409, "stale_revision")
                if kind == "liveactivity":
                    previous_route = self.db.execute("SELECT payload FROM flow_channels WHERE installation=?",
                                                     (installation,)).fetchone()
                    self.db.execute("DELETE FROM flow_channels WHERE installation=?", (installation,))
                    if registration:
                        if registration["environment"] != row["environment"]:
                            raise RequestError(400, "invalid_environment")
                        latest = self._latest_publication(registration, row["environment"])
                        if previous_route:
                            previous = json.loads(previous_route[0])
                            if (previous["channel"], previous["sessionID"]) == (registration["channel"], registration["sessionID"]):
                                previous_mode = previous.get("applied")
                                if previous_mode and (not latest or runtime_order(previous_mode["runtime"]) > runtime_order(latest["runtime"])):
                                    latest = previous_mode
                        if latest and runtime_order(latest["runtime"]) > runtime_order(registration["runtime"]):
                            events = self._mode_events(registration, latest, now)
                            registration["applied"] = latest
                        self._remember(installation, registration, True, now)
                        if self._ended(row["environment"], registration):
                            events = [self._end_event(registration, now)]
                if kind == "alert":
                    for binding in ended:
                        self._end_flow(row["environment"], binding, now)
                    events = self._route_alerts(row, registration, events, now, authority)
                    events = self._route_tasks(row, tasks, events, now)
                self._write_events(installation, revision, events, now, kind)
                self.db.execute(f"UPDATE installations SET {revision_key}=?,{hash_key}=?,updated=? WHERE id=?",
                                (revision, digest, now, installation))
                self.db.execute("COMMIT")
                self.wake()
                LOG.info("schedule platform=%s lane=%s events=%d ended=%d task_cancellations=%d",
                         row["platform"], kind, len(events), len(ended), sum("identifier" not in t for t in tasks))
            except BaseException:
                self.db.execute("ROLLBACK")
                raise
        return revision

    def _route_tasks(self, owner, tasks, events, now):
        installation, environment = owner["id"], owner["environment"]
        suppressed = set()
        # A transient Keychain outage must not let a phone replay a cancelled
        # reminder. Recover only this installation's previously proven routes.
        prior = {row["identifier"].split(".delivery.")[0]: row for row in self.db.execute(
            """SELECT r.identifier,r.channel,v.stamp,v.cancelled FROM task_routes r
               JOIN task_versions v ON r.channel=v.channel WHERE r.installation=? AND v.environment=?""",
            (installation, environment))}
        mapped = {t.get("identifier") for t in tasks}
        channels = {t["channel"] for t in tasks}
        self.db.execute("DELETE FROM task_routes WHERE installation=?", (installation,))
        for event in events:
            identifier = event["identifier"]
            if identifier in mapped or not identifier.startswith("task.reminder."):
                continue
            old = prior.get(identifier.split(".delivery.")[0])
            if old:
                if old["channel"] in channels:
                    suppressed.add(identifier)
                    continue
                channels.add(old["channel"])
                if old["cancelled"]:
                    suppressed.add(identifier)
                self.db.execute("INSERT INTO task_routes(installation,channel,identifier) VALUES(?,?,?)",
                                (installation, old["channel"], identifier))
        for task in tasks:
            channel, stamp = task["channel"], task["updatedAt"]
            identifier = task.get("identifier")
            latest = self.db.execute("SELECT stamp,cancelled FROM task_versions WHERE environment=? AND channel=?",
                                     (environment, channel)).fetchone()
            if identifier:
                self.db.execute("INSERT INTO task_routes(installation,channel,identifier) VALUES(?,?,?)",
                                (installation, channel, identifier))
            if latest and (stamp, identifier is None) < (latest["stamp"], latest["cancelled"]):
                if identifier:
                    suppressed.add(identifier)
                continue
            self.db.execute("""INSERT OR REPLACE INTO task_versions
                (environment,channel,stamp,cancelled,updated) VALUES(?,?,?,?,?)""",
                (environment, channel, stamp, identifier is None, now))
            if not identifier:
                self.db.execute("""UPDATE events SET state='cancelled',title='',body='',updated=?
                    WHERE transport_kind='alert' AND state IN ('queued','sending') AND (installation,identifier) IN
                    (SELECT r.installation,r.identifier FROM task_routes r JOIN installations i ON i.id=r.installation
                     WHERE r.channel=? AND i.environment=?)""", (now, channel, environment))
        return [e for e in events if e["identifier"] not in suppressed]

    def _ended(self, environment, binding):
        return self.db.execute("SELECT 1 FROM ended_flows WHERE environment=? AND channel=? AND session=?",
                               (environment, binding["channel"], binding["sessionID"])).fetchone() is not None

    @staticmethod
    def _end_event(registration, now):
        event = remote_event(registration, registration.get("applied", registration), now, False)
        event["activity_state"] = canonical(dict(json.loads(event["activity_state"]), endActivity=True))
        return event

    def _end_flow(self, environment, binding, now):
        # Session IDs are immutable. A terminal marker survives a new session
        # replacing its route, including when the receiving phone was offline.
        values = (environment, binding["channel"], binding["sessionID"])
        if self._ended(environment, binding):
            return
        self.db.execute("INSERT INTO ended_flows(environment,channel,session,updated) VALUES(?,?,?,?)", (*values, now))
        routes = self.db.execute("""SELECT r.*,i.revision FROM flow_alert_routes r
            JOIN installations i ON i.id=r.installation WHERE i.environment=? AND channel=? AND session=?""", values)
        for route in routes.fetchall():
            if not route["authority"]:
                self._cancel_reserves(route["installation"], route["revision"], json.loads(route["local_versions"]), now)
            self._write_events(route["installation"], route["revision"], [], now, "alert", flow_only=True)
        receivers = self.db.execute("""SELECT c.*,i.live_activity_revision FROM flow_channels c
            JOIN installations i ON i.id=c.installation WHERE i.environment=? AND channel=? AND session=? AND receiver=1""",
            values)
        for receiver in receivers.fetchall():
            event = self._end_event(json.loads(receiver["payload"]), now)
            self._write_events(receiver["installation"], receiver["live_activity_revision"], [event], now, "liveactivity")

    def _route_alerts(self, owner, binding, events, now, authority):
        # Alert routing is independent of ActivityKit registration and of Task reminders.
        installation = owner["id"]
        if binding and binding["channel"] is None:
            route = self.db.execute("SELECT channel FROM flow_alert_routes WHERE installation=? AND session=?",
                                    (installation, binding["sessionID"])).fetchone()
            binding = dict(binding, channel=route["channel"]) if route and (authority or owner["platform"] == "iOS") else None
        if not binding:
            self.db.execute("DELETE FROM flow_alert_routes WHERE installation=?", (installation,))
            return events
        channel, session = binding["channel"], binding["sessionID"]
        runtime = binding["runtime"]
        flow = [event for event in events if event["identifier"].startswith("flow.")]
        versions = [] if authority else [event["version"] for event in flow]
        if self._ended(owner["environment"], binding):
            self._cancel_reserves(installation, owner["revision"] or 0, versions, now)
            self.db.execute("DELETE FROM flow_alert_routes WHERE installation=? AND session!=?", (installation, session))
            return [e for e in events if not e["identifier"].startswith("flow.")]
        peers = self.db.execute("""SELECT r.*, i.platform, i.revision FROM flow_alert_routes r
            JOIN installations i ON i.id=r.installation WHERE channel=? AND session=? AND i.environment=?""",
            (channel, session, owner["environment"])).fetchall()
        latest = max((peer for peer in peers if authority or peer["installation"] == installation or peer["platform"] == "macOS"),
                     key=lambda peer: runtime_order(json.loads(peer["runtime"])), default=None)
        stale = latest and runtime_order(json.loads(latest["runtime"])) > runtime_order(runtime)
        if (authority and not stale) or (not authority and owner["platform"] == "macOS"):
            for peer in peers:
                if peer["installation"] == installation or (not authority and peer["platform"] != "iOS"):
                    continue
                if runtime_order(json.loads(peer["runtime"])) >= runtime_order(runtime):
                    continue
                self._cancel_reserves(peer["installation"], peer["revision"], json.loads(peer["local_versions"]), now)
                self._write_events(peer["installation"], peer["revision"], flow, now, "alert", flow_only=True)
                self.db.execute("UPDATE flow_alert_routes SET runtime=?, updated=? WHERE installation=?",
                                (canonical(runtime), now, peer["installation"]))
        if stale and (authority or owner["platform"] == "iOS"):
            # A phone can reconnect before CloudKit delivers the pause. Keep the
            # newest server schedule, including an empty paused schedule, on replay.
            runtime = json.loads(latest["runtime"])
            self._cancel_reserves(installation, owner["revision"] or 0, versions, now)
            events = [event for event in events if not event["identifier"].startswith("flow.")]
            events.extend(dict(row) for row in self.db.execute("""SELECT identifier, version, fire_at AS fireAt,
                title, body, badge, payload_hash AS source_hash FROM events WHERE installation=? AND identifier LIKE 'flow.%'
                AND transport_kind='alert' AND state IN ('queued','sending')""", (latest["installation"],)))
        self.db.execute("""INSERT OR REPLACE INTO flow_alert_routes
            (installation,channel,session,runtime,local_versions,updated,authority) VALUES (?,?,?,?,?,?,?)""",
            (installation, channel, session, canonical(runtime), canonical(versions), now, authority))
        return events

    def _cancel_reserves(self, installation, revision, versions, now):
        if not versions:
            return
        control = dict(identifier="control.cancelFlow", version=str(uuid.uuid4()), fireAt=now,
                       title="", body="", badge=0, activity_state=canonical(versions))
        self._write_events(installation, revision, [control], now, "background")

    def _write_events(self, installation, revision, events, now, kind, flow_only=False):
        existing = {row["identifier"]: row for row in self.db.execute(
            "SELECT * FROM events WHERE installation=? AND transport_kind=?", (installation, kind))
            if not flow_only or row["identifier"].startswith("flow.")}
        incoming = {event["identifier"] for event in events}
        for identifier in existing.keys() - incoming:
            self.db.execute("UPDATE events SET state='cancelled',title='',body='',activity_token='',activity_state='',revision=?,updated=? WHERE installation=? AND identifier=?",
                            (revision, now, installation, identifier))
        for event in events:
            next_attempt = event["fireAt"]
            if kind == "liveactivity" and event["identifier"] == MODE_IDENTIFIER:
                # ActivityKit orders pushes using whole Unix seconds. After an attempted push,
                # let the next state get a strictly later timestamp, coalescing rapid toggles.
                for previous in existing.values():
                    if previous["identifier"] == MODE_IDENTIFIER and previous["state"] == "queued" and not previous["attempts"]:
                        next_attempt = max(next_attempt, previous["next_attempt"])
                    if previous["attempts"] and previous["state"] != "cancelled":
                        next_attempt = max(next_attempt, math.floor(previous["updated"]) + 1)
            old = existing.get(event["identifier"])
            payload_hash = event.get("source_hash") or hashlib.sha256(canonical(event).encode()).hexdigest()
            if old is not None and old["version"] == event["version"]:
                # Versions identify immutable event contents. A terminal event
                # cannot be resurrected by a later full snapshot.
                if not hmac.compare_digest(old["payload_hash"], payload_hash):
                    raise RequestError(409, "version_reused")
                continue
            state = "queued" if event["fireAt"] + RETRY_WINDOW >= now else "expired"
            self.db.execute("""INSERT INTO events(installation,identifier,version,revision,fire_at,title,body,badge,payload_hash,state,attempts,next_attempt,updated,
                                   transport_kind,activity_token,activity_environment,activity_state)
                VALUES(?,?,?,?,?,?,?,?,?,?,0,?,?,?,?,?,?) ON CONFLICT(installation,identifier) DO UPDATE SET
                version=excluded.version,revision=excluded.revision,fire_at=excluded.fire_at,title=excluded.title,
                body=excluded.body,badge=excluded.badge,payload_hash=excluded.payload_hash,state=excluded.state,attempts=0,
                next_attempt=excluded.next_attempt,updated=excluded.updated,transport_kind=excluded.transport_kind,
                activity_token=excluded.activity_token,activity_environment=excluded.activity_environment,activity_state=excluded.activity_state""",
                (installation, event["identifier"], event["version"], revision, event["fireAt"],
                 event["title"] if state == "queued" else "", event["body"] if state == "queued" else "",
                 event["badge"], payload_hash, state, next_attempt, now, kind,
                 event.get("activity_token", "") if state == "queued" else "", event.get("activity_environment", ""),
                 event.get("activity_state", "") if state == "queued" else ""))

    def _remember(self, installation, payload, receiver, now):
        self.db.execute("""INSERT OR REPLACE INTO flow_channels
                        (installation,channel,session,receiver,payload,updated) VALUES(?,?,?,?,?,?)""",
                        (installation, payload["channel"], payload["sessionID"], receiver, canonical(payload), now))

    def _latest_publication(self, registration, environment):
        rows = self.db.execute("""SELECT c.payload FROM flow_channels c JOIN installations i ON i.id=c.installation
            WHERE c.channel=? AND c.session=? AND c.receiver=0 AND i.environment=?""",
            (registration["channel"], registration["sessionID"], environment))
        return max((json.loads(row[0]) for row in rows), key=lambda item: runtime_order(item["runtime"]), default=None)

    @staticmethod
    def _mode_events(registration, mode, now):
        events = [remote_event(registration, mode, now, False)]
        if has_boundary(mode) and mode["plannedEndAt"] + REFERENCE_DATE_OFFSET + 1 > now:
            events.append(remote_event(registration, mode, now, True))
        return events

    def publish_mode(self, installation, secret, payload, now):
        mode = validate_mode(payload, now)
        with self.lock, self.db:
            self.db.execute("BEGIN IMMEDIATE")
            sender = self.authenticate(installation, secret)
            if sender["platform"] != "macOS":
                raise RequestError(400, "invalid_platform")
            if self._ended(sender["environment"], mode):
                return mode["runtime"]["revision"]
            earlier = self.db.execute("SELECT payload FROM flow_channels WHERE installation=?", (installation,)).fetchone()
            if earlier and runtime_order(json.loads(earlier[0])["runtime"]) >= runtime_order(mode["runtime"]):
                return mode["runtime"]["revision"]
            latest = self._latest_publication(mode, sender["environment"])
            self._remember(installation, mode, False, now)
            if latest and runtime_order(latest["runtime"]) >= runtime_order(mode["runtime"]):
                return mode["runtime"]["revision"]
            rows = self.db.execute("""SELECT i.id,i.live_activity_revision,c.payload FROM flow_channels c
                JOIN installations i ON i.id=c.installation WHERE c.channel=? AND c.session=? AND c.receiver=1
                AND i.environment=?""", (mode["channel"], mode["sessionID"], sender["environment"])).fetchall()
            for row in rows:
                registration = json.loads(row["payload"])
                if runtime_order(mode["runtime"]) > runtime_order(registration.get("applied", registration)["runtime"]):
                    self._write_events(row["id"], row["live_activity_revision"], self._mode_events(registration, mode, now),
                                       now, "liveactivity")
                    registration["applied"] = mode
                    self._remember(row["id"], registration, True, now)
            self.wake()
        return mode["runtime"]["revision"]

    def claim(self, now: float) -> dict | None:
        with self.lock:
            # Expire before selecting, so restart/offline periods cannot create late alerts.
            self.db.execute("UPDATE events SET state='expired',title='',body='',activity_token='',activity_state='',updated=? WHERE state IN ('queued','sending') AND fire_at+?<?",
                            (now, RETRY_WINDOW, now))
            row = self.db.execute("""SELECT events.*,
                CASE WHEN transport_kind='liveactivity' THEN activity_token ELSE installations.token END AS token,
                CASE WHEN transport_kind='liveactivity' THEN activity_environment ELSE installations.environment END AS environment
                FROM events JOIN installations ON events.installation=installations.id
                WHERE events.state='queued' AND events.next_attempt<=? AND ((transport_kind='liveactivity' AND activity_token!='') OR (transport_kind!='liveactivity' AND installations.token!=''))
                ORDER BY events.next_attempt LIMIT 1""", (now,)).fetchone()
            if row is None:
                return None
            event = dict(row)
            self.db.execute("UPDATE events SET state='sending',attempts=attempts+1,updated=? WHERE installation=? AND identifier=? AND version=?",
                            (now, event["installation"], event["identifier"], event["version"]))
            event["attempts"] += 1
            return event

    def current(self, event: dict) -> bool:
        with self.lock:
            return self.db.execute("""SELECT 1 FROM events JOIN installations ON events.installation=installations.id
                WHERE installation=? AND identifier=? AND version=? AND events.revision=? AND state='sending'
                AND CASE WHEN transport_kind='liveactivity' THEN activity_token ELSE installations.token END=?
                AND CASE WHEN transport_kind='liveactivity' THEN activity_environment ELSE installations.environment END=?""",
                (event["installation"], event["identifier"], event["version"], event["revision"], event["token"], event["environment"])).fetchone() is not None

    def finish(self, event: dict, status: int | None, now: float) -> None:
        with self.lock:
            self.db.execute("BEGIN IMMEDIATE")
            try:
                if not self.current(event):
                    self.db.execute("COMMIT")
                    return
                retry = status is None or status in (429, 500, 503)
                delay = min(8, 2 ** (event["attempts"] - 1))
                if status == 200:
                    state = "sent"
                elif retry and event["attempts"] < MAX_ATTEMPTS and now + delay <= event["fire_at"] + RETRY_WINDOW:
                    state = "queued"
                else:
                    state = "expired"
                self.db.execute("UPDATE events SET state=?,next_attempt=?,title=CASE WHEN ?='queued' THEN title ELSE '' END,body=CASE WHEN ?='queued' THEN body ELSE '' END,activity_token=CASE WHEN ?='queued' THEN activity_token ELSE '' END,activity_state=CASE WHEN ?='queued' THEN activity_state ELSE '' END,updated=? WHERE installation=? AND identifier=? AND version=? AND revision=?",
                                (state, now + delay, state, state, state, state, now, event["installation"], event["identifier"], event["version"], event["revision"]))
                if status == 410 and event.get("transport_kind", "alert") == "alert":
                    self.db.execute("UPDATE installations SET token='' WHERE id=? AND token=?",
                                    (event["installation"], event["token"]))
                self.db.execute("COMMIT")
                self.wake()
            except BaseException:
                self.db.execute("ROLLBACK")
                raise

    def revision(self, installation: str, secret: str) -> int:
        with self.lock:
            return self.authenticate(installation, secret)["revision"] or 0

    def live_activity_revision(self, installation: str, secret: str) -> int:
        with self.lock:
            return self.authenticate(installation, secret)["live_activity_revision"] or 0

    def maintain(self, now: float) -> None:
        with self.lock:
            self.db.execute("DELETE FROM events WHERE state IN ('sent','cancelled','expired') AND updated<?", (now - 7 * 86400,))
            self.db.execute("DELETE FROM installations WHERE updated<? AND NOT EXISTS (SELECT 1 FROM events WHERE installation=installations.id)",
                            (now - 90 * 86400,))
            self.db.execute("DELETE FROM flow_channels WHERE updated<?", (now - 86400,))
            self.db.execute("DELETE FROM flow_alert_routes WHERE updated<?", (now - 86400,))
            self.db.execute("DELETE FROM ended_flows WHERE updated<?", (now - MAX_HORIZON,))
            self.db.execute("DELETE FROM task_versions WHERE updated<?", (now - MAX_HORIZON,))
            self.db.execute("DELETE FROM revoked_installations WHERE revoked_at<?", (now - 90 * 86400,))
            self.db.execute("PRAGMA wal_checkpoint(PASSIVE)")


def b64(value: bytes) -> str:
    return base64.urlsafe_b64encode(value).rstrip(b"=").decode("ascii")


def der_to_raw(signature: bytes) -> bytes:
    """Convert OpenSSL's DER ECDSA sequence to JOSE's fixed-width r||s."""
    if len(signature) < 8 or signature[0] != 0x30 or signature[1] != len(signature) - 2:
        raise ValueError("Invalid ES256 signature")
    offset, numbers = 2, []
    for _ in range(2):
        if offset + 2 > len(signature) or signature[offset] != 0x02:
            raise ValueError("Invalid ES256 integer")
        size = signature[offset + 1]
        value = signature[offset + 2:offset + 2 + size]
        if len(value) != size or not value or value[0] & 0x80:
            raise ValueError("Invalid ES256 integer")
        value = value.lstrip(b"\x00")
        if len(value) > 32:
            raise ValueError("Invalid ES256 width")
        numbers.append(value.rjust(32, b"\x00"))
        offset += size + 2
    if offset != len(signature):
        raise ValueError("Invalid ES256 length")
    return b"".join(numbers)


class APNs:
    def __init__(self):
        self.key_path = os.environ.get("APNS_KEY_PATH", "")
        self.key_id = os.environ.get("APNS_KEY_ID", "")
        self.team_id = os.environ.get("APNS_TEAM_ID", "")
        self.topic = os.environ.get("APNS_TOPIC", "com.shigorefu.thruflow")
        self.jwt, self.jwt_at = "", 0.0
        self.lock = threading.Lock()

    @property
    def ready(self) -> bool:
        if not (re.fullmatch(r"[A-Z0-9]{10}", self.key_id) and re.fullmatch(r"[A-Z0-9]{10}", self.team_id)
                and re.fullmatch(r"[A-Za-z0-9.-]{1,200}", self.topic) and self.key_path and Path(self.key_path).is_file()):
            return False
        try:
            self.authorization(time.time())
            return True
        except (OSError, ValueError, subprocess.SubprocessError):
            return False

    def authorization(self, now: float) -> str:
        with self.lock:
            if self.jwt and 0 <= now - self.jwt_at < 45 * 60:
                return self.jwt
            unsigned = b64(canonical({"alg": "ES256", "kid": self.key_id}).encode()) + "." + b64(canonical({"iss": self.team_id, "iat": int(now)}).encode())
            result = subprocess.run(["openssl", "dgst", "-sha256", "-sign", self.key_path], input=unsigned.encode(),
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3, check=True)
            self.jwt = unsigned + "." + b64(der_to_raw(result.stdout))
            self.jwt_at = now
            return self.jwt

    def send(self, event: dict, now: float) -> int | None:
        if not self.ready:
            return None
        host = "api.sandbox.push.apple.com" if event["environment"] == "sandbox" else "api.push.apple.com"
        is_live_activity = event.get("transport_kind", "alert") == "liveactivity"
        push_type = event.get("transport_kind", "alert")
        if push_type == "background":
            payload = {"aps": {"content-available": 1}, "cancel_flow_versions": json.loads(event["activity_state"])}
        elif is_live_activity:
            payload = live_activity_payload(event, now)
        else:
            payload = apns_payload({"identifier": event["identifier"], "version": event["version"], "fireAt": event["fire_at"],
                                    "title": event["title"], "body": event["body"], "badge": event["badge"]})
        collapse_id = hashlib.sha256((event["installation"] + ":" + event["identifier"]).encode()).hexdigest()
        # Every private value travels on stdin rather than in process arguments.
        lines = {
            "url": f"https://{host}/3/device/{event['token']}",
            "request": "POST", "data-binary": canonical(payload),
        }
        config = "".join(f'{key} = {json.dumps(value, ensure_ascii=False)}\n' for key, value in lines.items())
        headers = [f"authorization: bearer {self.authorization(now)}", f"apns-topic: {self.topic + '.push-type.liveactivity' if is_live_activity else self.topic}",
                   f"apns-push-type: {push_type}", f"apns-priority: {5 if push_type == 'background' else 10}", f"apns-expiration: {int(event['fire_at'] + RETRY_WINDOW)}",
                   f"apns-collapse-id: {collapse_id}", "content-type: application/json"]
        config += "".join(f'header = {json.dumps(header)}\n' for header in headers)
        try:
            result = subprocess.run(["curl", "--http2", "--silent", "--show-error", "--connect-timeout", "2", "--max-time", "5",
                                     "--max-filesize", "65536", "--output", "/dev/null", "--write-out", "%{http_code}", "--config", "-"],
                                    input=config.encode(), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=6, check=False)
            return int(result.stdout) if result.returncode == 0 and re.fullmatch(rb"[0-9]{3}", result.stdout) else None
        except (OSError, subprocess.SubprocessError):
            return None


class Worker:
    def __init__(self, store: Store, apns, clock=time.time):
        self.store, self.apns, self.clock = store, apns, clock
        self.stopped = threading.Event()
        self.pending = None
        self.claimed = None

    def stop(self) -> None:
        self.stopped.set()
        self.store.wake()

    def step(self) -> bool:
        # Keep a completed transport result until its durable transition succeeds.
        # A temporary SQLite failure must not strand a sending row or resend it.
        if self.pending is not None:
            event, status = self.pending
            self.store.finish(event, status, self.clock())
            self.pending = None
            return True
        if self.claimed is None:
            self.claimed = self.store.claim(self.clock())
        event = self.claimed
        if event is None:
            return False
        if not self.store.current(event):
            self.claimed = None
            return True
        if self.clock() > event["fire_at"] + RETRY_WINDOW:
            self.store.finish(event, 400, self.clock())
            self.claimed = None
            return True
        try:
            LOG.info("APNs dispatch lane=%s attempt=%d", event["transport_kind"], event["attempts"])
            status = self.apns.send(event, self.clock())
        except (OSError, ValueError, subprocess.SubprocessError):
            status = None
        LOG.info("APNs result lane=%s status=%s", event["transport_kind"], status)
        self.pending = event, status
        self.claimed = None
        self.store.finish(event, status, self.clock())
        self.pending = None
        return True

    def run(self) -> None:
        maintenance_at = 0
        while not self.stopped.is_set():
            # Capture before reading work. A commit between claim/deadline/wait
            # advances this generation, so the waiter cannot miss its wakeup.
            with self.store.lock:
                generation = self.store.generation
            try:
                now = self.clock()
                if now >= maintenance_at:
                    self.store.maintain(now)
                    maintenance_at = now + 3600
                if self.step():
                    continue
                deadline = self.store.next_deadline()
                wake_at = min(maintenance_at, deadline) if deadline is not None else maintenance_at
                timeout = wake_at - self.clock()
            except (OSError, sqlite3.Error):
                # A failing store must not kill the sole delivery worker or spin.
                timeout = 1
            self.store.wait(generation, self.stopped, timeout)


class Server(ThreadingHTTPServer):
    daemon_threads = True
    request_queue_size = 32

    def __init__(self, address, store: Store, apns):
        self.store, self.apns = store, apns
        # Bound concurrent request handlers, including slow body readers.
        self.slots = threading.BoundedSemaphore(16)
        super().__init__(address, Handler)

    def process_request(self, request, client_address):
        if not self.slots.acquire(blocking=False):
            request.close()
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()

    def handle_error(self, request, client_address):
        # Never print a request, token, payload, authentication header or traceback.
        pass


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    server_version = "ThruFlowPush/1"
    sys_version = ""

    def setup(self):
        super().setup()
        self.connection.settimeout(5)

    def log_message(self, format, *args):
        pass

    def response(self, status: int, payload: dict):
        data = canonical(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/health":
            self.response(200, {"ready": bool(self.server.apns.ready)})
        else:
            self.response(404, {"error": "not_found"})

    def do_DELETE(self):
        try:
            match = PATH.fullmatch(urlsplit(self.path).path)
            if match is None or match.group(2) or urlsplit(self.path).query:
                raise RequestError(404, "not_found")
            installation = checked_uuid(match.group(1)).lower()
            authorization = self.headers.get("Authorization", "")
            if not authorization.startswith("Bearer ") or not SECRET.fullmatch(authorization[7:]):
                raise RequestError(401, "unauthorized")
            if self.headers.get("Transfer-Encoding") or self.headers.get("Content-Length", "0") != "0":
                raise RequestError(400, "unexpected_body")
            self.server.store.revoke(installation, authorization[7:], time.time())
            self.response(200, {"revoked": True})
        except RequestError as error:
            self.response(error.status, {"error": error.code})
        except (OSError, sqlite3.Error):
            self.response(503, {"error": "temporarily_unavailable"})

    def do_PUT(self):
        try:
            match = PATH.fullmatch(urlsplit(self.path).path)
            if match is None or urlsplit(self.path).query:
                raise RequestError(404, "not_found")
            installation = checked_uuid(match.group(1)).lower()
            authorization = self.headers.get("Authorization", "")
            if not authorization.startswith("Bearer ") or not SECRET.fullmatch(authorization[7:]):
                raise RequestError(401, "unauthorized")
            secret = authorization[7:]
            content_length = self.headers.get("Content-Length", "")
            if self.headers.get("Transfer-Encoding") or not re.fullmatch(r"[0-9]{1,8}", content_length):
                raise RequestError(400, "invalid_length")
            length = int(content_length)
            if length > MAX_BODY:
                raise RequestError(413, "body_too_large")
            try:
                body = self.rfile.read(length)
                if len(body) != length:
                    raise RequestError(400, "incomplete_body")
                payload = json.loads(body.decode("utf-8"), parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
            except (UnicodeError, ValueError, RecursionError):
                raise RequestError(400, "invalid_json") from None
            if match.group(2):
                # Authenticate before exposing service readiness.
                with self.server.store.lock:
                    self.server.store.authenticate(installation, secret)
                is_live_cancel = (match.group(2) == "/live-activity" and isinstance(payload, dict)
                                  and "event" in payload and payload["event"] is None)
                authoritative = (match.group(2) == "/schedule" and isinstance(payload, dict)
                                 and ("tasks" in payload or "endedFlows" in payload))
                if not self.server.apns.ready and not is_live_cancel and not authoritative:
                    raise RequestError(503, "provider_unavailable")
                replace = {"/live-activity": self.server.store.replace_live_activity, "/flow-mode": self.server.store.publish_mode,
                           "/schedule": self.server.store.replace}[match.group(2)]
                revision = replace(installation, secret, payload, time.time())
                self.response(200, {"accepted": True, "revision": revision})
            else:
                self.server.store.register(installation, secret, payload, time.time())
                self.response(200, {"ready": bool(self.server.apns.ready),
                                    "revision": self.server.store.revision(installation, secret),
                                    "serverAuthoritySupported": True,
                                    "liveActivitySupported": payload["platform"] == "iOS", "flowModeSupported": True, "flowAlertsSupported": True,
                                    "liveActivityReady": bool(self.server.apns.ready) and payload["platform"] == "iOS",
                                    "liveActivityRevision": self.server.store.live_activity_revision(installation, secret)})
        except RequestError as error:
            self.response(error.status, {"error": error.code})
        except (UnicodeError, ValueError, TypeError, OverflowError):
            self.response(400, {"error": "invalid_payload"})
        except (OSError, sqlite3.Error):
            self.response(503, {"error": "temporarily_unavailable"})


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    os.umask(0o077)
    path = os.environ.get("NOTIFICATION_DB", "/state/notifications.sqlite3")
    store = Store(path, int(os.environ.get("MAX_INSTALLATIONS", "10000")))
    apns = APNs()
    worker = Worker(store, apns)
    thread = threading.Thread(target=worker.run, name="notification-worker", daemon=True)
    thread.start()
    server = Server((os.environ.get("LISTEN_HOST", "0.0.0.0"), int(os.environ.get("LISTEN_PORT", "8080"))), store, apns)
    def stop(_signal, _frame):
        # shutdown must run outside the serve_forever thread.
        threading.Thread(target=server.shutdown, daemon=True).start()
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    try:
        server.serve_forever(poll_interval=0.5)
    finally:
        worker.stop()
        # The bounded APNs subprocess may still be finishing; never close its DB.
        thread.join()
        server.server_close()
        store.close()


if __name__ == "__main__":
    main()
