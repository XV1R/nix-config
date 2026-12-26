import hmac
import json
import math
import os
import re
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from email.header import Header
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.error import URLError
from urllib.parse import parse_qs, quote, urlsplit
from urllib.request import Request, urlopen
from uuid import uuid4


SCHEMA = """
CREATE TABLE IF NOT EXISTS health_records (
    record_id TEXT PRIMARY KEY,
    record_type TEXT NOT NULL,
    start_time TEXT NOT NULL,
    end_time TEXT,
    source_app TEXT,
    payload_json TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS health_records_type_start ON health_records (record_type, start_time);
CREATE INDEX IF NOT EXISTS health_records_updated ON health_records (updated_at);
CREATE TABLE IF NOT EXISTS sync_runs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    received_at TEXT NOT NULL,
    upserted INTEGER NOT NULL,
    deleted INTEGER NOT NULL,
    device_id TEXT
);
CREATE TABLE IF NOT EXISTS reminders (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    body TEXT,
    todoist_task_id TEXT,
    priority TEXT NOT NULL DEFAULT 'default',
    persistent INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'pending',
    snoozed_until TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS reminder_events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    reminder_id TEXT NOT NULL,
    action TEXT NOT NULL,
    snooze_minutes INTEGER,
    created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS reminder_events_created ON reminder_events (created_at);
"""

METRICS = {
    "sleep": ("duration_minutes", sum),
    "steps": ("count", sum),
    "resting_heart_rate": ("bpm", lambda xs: sum(xs) / len(xs)),
    "heart_rate_variability": ("rmssd_millis", lambda xs: sum(xs) / len(xs)),
    "heart_rate": ("bpm", lambda xs: sum(value * weight for value, weight in xs) / sum(weight for _, weight in xs)),
    "active_calories": ("kilocalories", sum),
    "exercise_session": ("duration_minutes", sum),
}
PRIORITIES = {"min": 1, "low": 2, "default": 3, "high": 4, "max": 5, "urgent": 5}
MAX_BODY = 4 * 1024 * 1024


class APIError(ValueError):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


def utc_string(value):
    return value.astimezone(timezone.utc).isoformat(timespec="microseconds").replace("+00:00", "Z")


def now():
    return utc_string(datetime.now(timezone.utc))


def timestamp(value, name, *, allow_date=False):
    if not isinstance(value, str):
        raise APIError(400, f"{name} must be an ISO 8601 timestamp")
    try:
        value = re.sub(r"(\.\d{6})\d+(?=Z|[+-]|$)", r"\1", value)
        parsed = datetime.fromisoformat(value[:-1] + "+00:00" if value.endswith("Z") else value)
        if parsed.tzinfo is None:
            if not allow_date or len(value) != 10:
                raise ValueError
            parsed = parsed.replace(tzinfo=timezone.utc)
        return utc_string(parsed)
    except (ValueError, OverflowError):
        raise APIError(400, f"{name} must be an ISO 8601 timestamp with a timezone") from None


def string(data, key, *, required=False):
    value = data.get(key)
    if value is None and not required:
        return None
    if not isinstance(value, str) or (required and not value.strip()):
        raise APIError(400, f"{key} must be {'a nonempty' if required else 'a'} string")
    return value


def positive_int(value, name, maximum):
    if isinstance(value, str) and value.isascii() and value.isdecimal() and len(value) <= 10:
        value = int(value)
    if type(value) is not int or not 1 <= value <= maximum:
        raise APIError(400, f"{name} must be an integer from 1 to {maximum}")
    return value


def open_db(path):
    db = sqlite3.connect(path)
    db.row_factory = sqlite3.Row
    return db


def init_db(path):
    with closing(open_db(path)) as db:
        db.execute("PRAGMA journal_mode=WAL")
        db.executescript(SCHEMA)


def sync(db, data):
    upserts, deletions = data.get("upserts", []), data.get("deletions", [])
    if not isinstance(upserts, list) or not isinstance(deletions, list):
        raise APIError(400, "upserts and deletions must be arrays")
    device_id = string(data, "device_id")
    records = {}
    for record in upserts:
        if not isinstance(record, dict):
            raise APIError(400, "each upsert must be an object")
        record_id = string(record, "record_id", required=True)
        record_type = string(record, "record_type", required=True)
        start = timestamp(record.get("start_time"), "start_time")
        end = timestamp(record["end_time"], "end_time") if record.get("end_time") is not None else None
        if end is not None and end < start:
            raise APIError(400, "end_time must not precede start_time")
        if "payload" not in record:
            raise APIError(400, "payload is required")
        records[record_id] = (
            record_type, start, end, string(record, "source_app"), json.dumps(record["payload"], allow_nan=False)
        )
    if any(not isinstance(item, str) or not item.strip() for item in deletions):
        raise APIError(400, "deletions must contain nonempty record IDs")
    reconcile_since = None
    if "reconcile_since" in data:
        reconcile_since = timestamp(data["reconcile_since"], "reconcile_since")
    seen = data.get("reconcile_ids", [])
    if "reconcile_ids" in data and (
        reconcile_since is None or not isinstance(seen, list)
        or any(not isinstance(item, str) or not item.strip() for item in seen)
    ):
        raise APIError(400, "reconcile_ids must contain nonempty record IDs and requires reconcile_since")
    with db:
        db.execute("BEGIN IMMEDIATE")
        received_at = now()
        db.executemany(
            """INSERT INTO health_records
                (record_id, record_type, start_time, end_time, source_app, payload_json, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(record_id) DO UPDATE SET record_type=excluded.record_type,
                start_time=excluded.start_time, end_time=excluded.end_time, source_app=excluded.source_app,
                payload_json=excluded.payload_json, updated_at=excluded.updated_at, deleted=0
                WHERE deleted OR record_type IS NOT excluded.record_type OR start_time IS NOT excluded.start_time
                    OR end_time IS NOT excluded.end_time OR source_app IS NOT excluded.source_app
                    OR payload_json IS NOT excluded.payload_json""",
            [(record_id, *record, received_at) for record_id, record in records.items()],
        )
        deleted = db.executemany(
            "UPDATE health_records SET deleted=1, updated_at=? WHERE record_id=? AND deleted=0",
            [(received_at, record_id) for record_id in dict.fromkeys(deletions)],
        ).rowcount
        if reconcile_since is not None:
            db.execute("CREATE TEMP TABLE IF NOT EXISTS reconcile_seen (record_id TEXT PRIMARY KEY)")
            db.execute("DELETE FROM reconcile_seen")
            db.executemany(
                "INSERT OR IGNORE INTO reconcile_seen (record_id) VALUES (?)",
                ((record_id,) for record_id in set(seen).union(records)),
            )
            deleted += db.execute(
                """UPDATE health_records SET deleted=1, updated_at=?
                WHERE deleted=0 AND start_time>=? AND record_id NOT IN (SELECT record_id FROM reconcile_seen)""",
                (received_at, reconcile_since),
            ).rowcount
        db.execute(
            "INSERT INTO sync_runs (received_at, upserted, deleted, device_id) VALUES (?, ?, ?, ?)",
            (received_at, len(records), deleted, device_id),
        )
    return {"upserted": len(records), "deleted": deleted}


def health_record(row):
    record = dict(row)
    record["payload"] = json.loads(record.pop("payload_json"))
    del record["deleted"]
    return record


def records(db, query):
    limit = positive_int(query.get("limit", "100"), "limit", 500)
    where, params = ["deleted=0"], []
    if "type" in query:
        where.append("record_type=?")
        params.append(query["type"])
    if "since" in query:
        where.append("start_time>=?")
        params.append(timestamp(query["since"], "since", allow_date=True))
    return [
        health_record(row)
        for row in db.execute(
            f"SELECT * FROM health_records WHERE {' AND '.join(where)} ORDER BY start_time DESC, record_id LIMIT ?",
            (*params, limit),
        )
    ]


def metric_value(record, field):
    payload = record["payload"]
    value = payload.get(field) if isinstance(payload, dict) else None
    if value is None and field == "duration_minutes" and record["end_time"] is not None:
        end = datetime.fromisoformat(record["end_time"].replace("Z", "+00:00"))
        start = datetime.fromisoformat(record["start_time"].replace("Z", "+00:00"))
        duration = end - start
        return duration.total_seconds() / 60
    if value is None and record["record_type"] == "heart_rate" and isinstance(payload, dict):
        samples = payload.get("samples")
        if isinstance(samples, list):
            values = [sample.get("bpm") for sample in samples if isinstance(sample, dict)]
            values = [bpm for bpm in values if is_metric(bpm)]
            return sum(values) / len(values) if values else None
    return value if is_metric(value) else None


def is_metric(value):
    return type(value) in (int, float) and 0 <= value <= 1e100 and math.isfinite(value)


def heart_rate_weight(payload):
    count = payload.get("sample_count")
    if type(count) is int and 0 < count <= 1e100:
        return count
    samples = payload.get("samples")
    return (len(samples) or 1) if isinstance(samples, list) else 1


def summary(db, query):
    days = positive_int(query.get("days", "7"), "days", 365)
    since = utc_string(datetime.now(timezone.utc) - timedelta(days=days))
    counts, latest, values = {}, {}, {}
    with db:
        db.execute("BEGIN")
        last_sync = db.execute("SELECT received_at FROM sync_runs ORDER BY id DESC LIMIT 1").fetchone()
        rows = db.execute(
            "SELECT * FROM health_records WHERE deleted=0 AND start_time>=? ORDER BY start_time DESC, record_id",
            (since,),
        )
        for row in rows:
            kind = row["record_type"]
            counts[kind] = counts.get(kind, 0) + 1
            if kind not in METRICS:
                continue
            field, _ = METRICS[kind]
            record = health_record(row)
            value = metric_value(record, field)
            if value is None:
                continue
            latest.setdefault(kind, {"start_time": record["start_time"], field: value})
            if kind == "heart_rate":
                value = value, heart_rate_weight(record["payload"])
            values.setdefault(kind, {}).setdefault(record["start_time"][:10], []).append(value)
    daily = {
        kind: {day: {METRICS[kind][0]: round(METRICS[kind][1](xs), 2)} for day, xs in by_day.items()}
        for kind, by_day in values.items()
    }
    return {"last_sync": last_sync[0] if last_sync else None, "counts": counts, "latest": latest, "daily": daily}


def reminder_object(row):
    return dict(row) | {"persistent": bool(row["persistent"])}


def create_reminder(db, data):
    title = string(data, "title", required=True)
    body = string(data, "body")
    task = string(data, "todoist_task_id")
    priority = data.get("priority", "default")
    if not isinstance(priority, str) or priority not in PRIORITIES:
        raise APIError(400, f"priority must be one of {', '.join(PRIORITIES)}")
    persistent = data.get("persistent", True)
    if type(persistent) is not bool:
        raise APIError(400, "persistent must be a boolean")
    snooze = positive_int(data["snooze_minutes"], "snooze_minutes", 10080) if "snooze_minutes" in data else 30
    reminder_id = uuid4().hex
    with db:
        created_at = now()
        row = db.execute(
            """INSERT INTO reminders (id, title, body, todoist_task_id, priority, persistent, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?) RETURNING *""",
            (reminder_id, title, body, task, priority, persistent, created_at, created_at),
        ).fetchone()
    return reminder_object(row), snooze


def reminders(db, query):
    status = query.get("status", "pending")
    if status not in {"all", "pending", "snoozed", "done"}:
        raise APIError(400, "status must be all, pending, snoozed or done")
    with db:
        db.execute("BEGIN IMMEDIATE")
        current_time = now()
        db.execute(
            """UPDATE reminders SET status='pending', snoozed_until=NULL, updated_at=?
            WHERE status='snoozed' AND snoozed_until<=?""",
            (current_time, current_time),
        )
        where, params = ("", ()) if status == "all" else ("WHERE status=?", (status,))
        return [
            reminder_object(row)
            for row in db.execute(f"SELECT * FROM reminders {where} ORDER BY created_at DESC, id", params)
        ]


def act_on_reminder(db, reminder_id, action, minutes=None):
    with db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute("SELECT * FROM reminders WHERE id=?", (reminder_id,)).fetchone()
        if row is None:
            raise APIError(404, "reminder not found")
        if row["status"] == "done":
            if action == "done":
                return reminder_object(row)
            raise APIError(409, "reminder is already done")
        current_time = datetime.now(timezone.utc)
        until = utc_string(current_time + timedelta(minutes=minutes)) if minutes is not None else None
        updated_at = utc_string(current_time)
        row = db.execute(
            "UPDATE reminders SET status=?, snoozed_until=?, updated_at=? WHERE id=? RETURNING *",
            ("done" if action == "done" else "snoozed", until, updated_at, reminder_id),
        ).fetchone()
        db.execute(
            "INSERT INTO reminder_events (reminder_id, action, snooze_minutes, created_at) VALUES (?, ?, ?, ?)",
            (reminder_id, action, minutes, updated_at),
        )
    return reminder_object(row)


def events(db, query):
    since = timestamp(query["since"], "since", allow_date=True) if "since" in query else ""
    return [
        dict(row)
        for row in db.execute(
            """SELECT e.*, r.title, r.todoist_task_id FROM reminder_events e
            JOIN reminders r ON e.reminder_id=r.id WHERE e.created_at>? ORDER BY e.created_at, e.id""",
            (since,),
        )
    ]


def action_signature(token, path, minutes):
    return hmac.digest(token.encode(), f"{path}?minutes={minutes or ''}".encode(), "sha256").hex()


def send_notification(server, reminder, snooze):
    actions = []
    for action, minutes, label in (
        ("done", None, "Done"),
        ("snooze", snooze, f"Snooze {snooze}m"),
        ("snooze", 120, "Snooze 2h"),
    ):
        path = f"/v1/reminders/{reminder['id']}/{action}"
        query = f"?minutes={minutes}" if minutes is not None else ""
        spec = f"http, {label}, {server.public_url}{path}{query}, method=POST, clear=true"
        if server.token:
            spec += f", headers.X-Reminder-Action={action_signature(server.token, path, minutes)}"
        actions.append(spec)
    topic_url = f"{server.ntfy_url}/{quote(server.ntfy_topic, safe='')}"
    title = reminder["title"]
    header_title = title.replace("\r\n", " ").replace("\r", " ").replace("\n", " ")
    headers = {
        "Content-Type": "text/plain; charset=utf-8",
        "X-Title": Header(header_title, "utf-8").encode(linesep=" "),
        "X-Priority": str(PRIORITIES[reminder["priority"]]),
        "X-Actions": "; ".join(actions),
    }
    if reminder["persistent"]:
        headers["X-Tags"] = "hermes-persistent"
    request = Request(topic_url, data=(reminder["body"] or title).encode(), headers=headers, method="POST")
    with urlopen(request, timeout=5):
        pass


def reject_json_constant(value):
    raise ValueError(f"invalid JSON constant: {value}")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def setup(self):
        self.request.settimeout(15)
        super().setup()

    def reply(self, status, data):
        body = json.dumps(data, allow_nan=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def read_json(self):
        if self.headers.get("Transfer-Encoding"):
            raise APIError(400, "Transfer-Encoding is not supported")
        length = self.headers.get("Content-Length", "0")
        if not length.isascii() or not length.isdecimal() or len(length) > 10:
            raise APIError(400, "invalid Content-Length")
        length = int(length)
        if length > MAX_BODY:
            raise APIError(413, "request body too large")
        if length == 0:
            return {}
        try:
            data = json.loads(self.rfile.read(length).decode(), parse_constant=reject_json_constant)
            # SQLite and ntfy require Unicode scalar values, not unpaired surrogates.
            json.dumps(data, allow_nan=False, ensure_ascii=False).encode()
        except (ValueError, UnicodeError, RecursionError):
            raise APIError(400, "invalid JSON body") from None
        if not isinstance(data, dict):
            raise APIError(400, "request body must be an object")
        return data

    def handle_api(self):
        try:
            path = urlsplit(self.path)
        except ValueError:
            self.reply(400, {"error": "invalid request URL"})
            return
        if self.command == "GET" and path.path == "/healthz":
            self.reply(200, {"status": "ok"})
            return
        query = {k: v[-1] for k, v in parse_qs(path.query, keep_blank_values=True).items()}
        parts = path.path.split("/")
        is_action = (
            self.command == "POST" and len(parts) == 5 and parts[1:3] == ["v1", "reminders"]
            and parts[4] in {"done", "snooze"}
        )
        token = self.server.token
        try:
            signed_action = False
            if token and not hmac.compare_digest(
                self.headers.get("Authorization", "").encode(), f"Bearer {token}".encode()
            ):
                if is_action:
                    minutes = query.get("minutes") if parts[4] == "snooze" else None
                    signed_action = hmac.compare_digest(
                        self.headers.get("X-Reminder-Action", "").encode(),
                        action_signature(token, path.path, minutes).encode(),
                    )
                if not signed_action:
                    raise APIError(401, "unauthorized")
            with closing(open_db(self.server.db_path)) as db:
                status, result = self.dispatch(db, path.path, query, parts if is_action else None, signed_action)
        except APIError as exc:
            status, result = exc.status, {"error": str(exc)}
        except TimeoutError:
            status, result = 408, {"error": "request timed out"}
        except sqlite3.Error:
            status, result = 503, {"error": "database unavailable"}
        self.reply(status, result)

    def dispatch(self, db, path, query, action_parts, signed_action):
        if self.command == "GET":
            if path == "/v1/health/summary":
                return 200, summary(db, query)
            if path == "/v1/health/records":
                return 200, records(db, query)
            if path == "/v1/reminders":
                return 200, reminders(db, query)
            if path == "/v1/reminders/events":
                return 200, events(db, query)
        if self.command == "POST":
            if path == "/v1/health/sync":
                return 200, sync(db, self.read_json())
            if path == "/v1/reminders":
                reminder, snooze = create_reminder(db, self.read_json())
                if self.server.ntfy_url and self.server.ntfy_topic:
                    try:
                        send_notification(self.server, reminder, snooze)
                    except (URLError, OSError, ValueError):
                        reminder["notification_sent"] = False
                    else:
                        reminder["notification_sent"] = True
                return 201, reminder
            if action_parts:
                _, _, _, reminder_id, action = action_parts
                minutes = None
                if action == "snooze":
                    if "minutes" in query or signed_action:
                        raw = query.get("minutes")
                    else:
                        raw = self.read_json().get("minutes")
                    minutes = positive_int(raw, "minutes", 10080)
                return 200, act_on_reminder(db, reminder_id, action, minutes)
        raise APIError(404, "not found")

    do_GET = do_POST = handle_api


def make_server(address, db_path, *, token="", ntfy_url="", ntfy_topic="", public_url=""):
    init_db(db_path)
    server = ThreadingHTTPServer(address, Handler)
    server.db_path = db_path
    server.token = token
    server.ntfy_url = ntfy_url.rstrip("/")
    server.ntfy_topic = ntfy_topic
    server.public_url = public_url.rstrip("/")
    return server


def main():
    token_file = os.getenv("HEALTH_BRIDGE_TOKEN_FILE")
    if token_file:
        with open(token_file, encoding="utf-8") as file:
            token = file.read().strip()
    else:
        token = os.getenv("HEALTH_BRIDGE_TOKEN", "").strip()
    with make_server(
        ("127.0.0.1", int(os.getenv("HEALTH_BRIDGE_PORT", "8787"))),
        os.getenv("HEALTH_BRIDGE_DB", "/var/lib/health-bridge/health.db"),
        token=token,
        ntfy_url=os.getenv("NTFY_URL", ""),
        ntfy_topic=os.getenv("NTFY_TOPIC", ""),
        public_url=os.getenv("PUBLIC_URL", "https://titan.taildcacd.ts.net:8443"),
    ) as server:
        server.serve_forever()


if __name__ == "__main__":
    main()
