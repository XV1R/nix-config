import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest
from datetime import datetime, timedelta, timezone
from email.header import decode_header, make_header
from pathlib import Path
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import Request, urlopen

import server


class BridgeTest(unittest.TestCase):
    def setUp(self):
        folder = self.enter_temp()
        self.db_path = f"{folder}/test.db"
        self.start_server()

    def enter_temp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        return directory.name

    def start_server(self, **settings):
        self.http = server.make_server(("127.0.0.1", 0), self.db_path, **settings)
        thread = threading.Thread(target=self.http.serve_forever, kwargs={"poll_interval": 0.01})
        thread.start()
        self.addCleanup(self.http.server_close)
        self.addCleanup(thread.join)
        self.addCleanup(self.http.shutdown)
        self.url = f"http://127.0.0.1:{self.http.server_port}"

    def request(self, path, data=None, *, method=None, headers=None):
        if isinstance(data, dict):
            data = json.dumps(data).encode()
        request = Request(self.url + path, data=data, method=method, headers=headers or {})
        try:
            with urlopen(request, timeout=2) as response:
                return response.status, json.load(response)
        except HTTPError as error:
            with error:
                return error.code, json.load(error)

    def record(self, kind, payload, *, record_id=None, when=None, end_time=None):
        return {
            "record_id": record_id or kind,
            "record_type": kind,
            "start_time": when or server.now(),
            "end_time": end_time,
            "source_app": "example.health",
            "payload": payload,
        }

    def test_empty_routes_and_sync(self):
        self.assertEqual(self.request("/healthz"), (200, {"status": "ok"}))
        self.assertEqual(
            self.request("/v1/health/summary"),
            (200, {"last_sync": None, "counts": {}, "latest": {}, "daily": {}}),
        )
        for path in ("/v1/health/records", "/v1/reminders", "/v1/reminders/events"):
            self.assertEqual(self.request(path), (200, []))
        self.assertEqual(self.request("/v1/health/sync", {}), (200, {"upserted": 0, "deleted": 0}))
        self.assertIsNotNone(self.request("/v1/health/summary")[1]["last_sync"])

    def test_sync_reads_filters_and_idempotent_soft_deletes(self):
        old = self.record("steps", {"count": 5}, record_id="old", when="2022-01-02T02:00:00.123456789+02:00")
        new = self.record("steps", {"count": 7})
        body = {"device_id": "pixel", "upserts": [old, new], "deletions": ["unknown"]}
        for _ in range(2):
            self.assertEqual(self.request("/v1/health/sync", body), (200, {"upserted": 2, "deleted": 0}))
        _, rows = self.request("/v1/health/records?type=steps")
        self.assertEqual([r["record_id"] for r in rows], ["steps", "old"])
        self.assertEqual(rows[1]["start_time"], "2022-01-02T00:00:00.123456Z")
        self.assertEqual(rows[0]["payload"], {"count": 7})
        self.assertEqual(self.request("/v1/health/records?type=steps&since=2023-01-01&limit=1"), (200, rows[:1]))
        self.assertEqual(self.request("/v1/health/records?type=sleep"), (200, []))
        removal = {"deletions": ["steps", "steps"]}
        self.assertEqual(self.request("/v1/health/sync", removal), (200, {"upserted": 0, "deleted": 1}))
        self.assertEqual(self.request("/v1/health/sync", removal), (200, {"upserted": 0, "deleted": 0}))
        self.assertEqual(self.request("/v1/health/records"), (200, rows[1:]))
        self.assertEqual(self.request("/v1/health/summary")[1]["counts"], {})
        self.assertEqual(self.request("/v1/health/sync", {"upserts": [new]}), (200, {"upserted": 1, "deleted": 0}))
        self.assertEqual(self.request("/v1/health/records?limit=1")[1][0]["record_id"], "steps")
        with server.closing(server.open_db(self.db_path)) as db:
            self.assertEqual(db.execute("PRAGMA journal_mode").fetchone()[0], "wal")
            self.assertEqual(db.execute("SELECT device_id FROM sync_runs WHERE id=1").fetchone()[0], "pixel")

    def test_summary_latest_and_daily_aggregates(self):
        current = datetime.now(timezone.utc).replace(hour=12, minute=0, second=0, microsecond=0)
        stamp = server.utc_string(current)
        earlier = server.utc_string(current - timedelta(hours=2))
        inputs = [
            ("sleep", {}, "duration_minutes", 120),
            ("steps", {"count": 700}, "count", 700),
            ("resting_heart_rate", {"bpm": 55}, "bpm", 55),
            ("heart_rate_variability", {"rmssd_millis": 40}, "rmssd_millis", 40),
            ("heart_rate", {"samples": [{"bpm": 60}, {"bpm": 70}]}, "bpm", 65),
            ("active_calories", {"kilocalories": 320}, "kilocalories", 320),
            ("exercise_session", {"duration_minutes": 30}, "duration_minutes", 30),
        ]
        rows = [self.record(kind, payload, when=earlier, end_time=stamp) for kind, payload, *_ in inputs]
        rows += [
            self.record("steps", {"count": 500}, record_id="latest", when=stamp),
            self.record("resting_heart_rate", {"bpm": 65}, record_id="new-rhr", when=stamp),
        ]
        self.assertEqual(self.request("/v1/health/sync", {"upserts": rows})[0], 200)
        code, result = self.request("/v1/health/summary?days=7")
        self.assertEqual(code, 200)
        self.assertIsNotNone(result["last_sync"])
        for kind, _, field, value in inputs:
            with self.subTest(kind=kind):
                self.assertEqual(result["counts"][kind], 2 if kind in {"steps", "resting_heart_rate"} else 1)
                latest = {"steps": 500, "resting_heart_rate": 65}.get(kind, value)
                daily = {"steps": 1200, "resting_heart_rate": 60}.get(kind, value)
                self.assertEqual(result["latest"][kind][field], latest)
                self.assertEqual(result["daily"][kind], {stamp[:10]: {field: daily}})

    def test_daily_heart_rate_weights_each_record_by_sample_count(self):
        stamp = server.now()
        records = [
            self.record("heart_rate", {"bpm": 90, "sample_count": 6}, record_id="counted", when=stamp),
            self.record("heart_rate", {"samples": [{"bpm": 60}, {"bpm": 70}, {"bpm": 80}]},
                        record_id="samples", when=stamp),
            self.record("heart_rate", {"bpm": 50}, record_id="single", when=stamp),
        ]
        self.assertEqual(self.request("/v1/health/sync", {"upserts": records})[0], 200)
        code, result = self.request("/v1/health/summary")
        self.assertEqual(code, 200)
        self.assertEqual(result["daily"]["heart_rate"][stamp[:10]], {"bpm": 80})

    def test_reconcile_backfill_keeps_seen_ids_and_soft_deletes_only_missing_recent_rows(self):
        cutoff = "2026-01-01T00:00:00Z"
        old = self.record("steps", {"count": 1}, record_id="old", when="2025-12-31T23:59:59Z")
        missing = self.record("steps", {"count": 2}, record_id="missing", when=cutoff)
        seen = self.record("steps", {"count": 3}, record_id="previous-page", when=cutoff)
        included = self.record("steps", {"count": 4}, record_id="included", when=cutoff)
        self.assertEqual(self.request("/v1/health/sync", {"upserts": [old, missing, seen]})[0], 200)

        snapshot = {"reconcile_since": cutoff, "reconcile_ids": ["previous-page"], "upserts": [included]}
        self.assertEqual(self.request("/v1/health/sync", snapshot), (200, {"upserted": 1, "deleted": 1}))
        self.assertEqual(self.request("/v1/health/sync", snapshot), (200, {"upserted": 1, "deleted": 0}))
        self.assertEqual(
            {row["record_id"] for row in self.request("/v1/health/records")[1]},
            {"old", "previous-page", "included"},
        )
        with server.closing(server.open_db(self.db_path)) as db:
            self.assertEqual(db.execute("SELECT deleted FROM health_records WHERE record_id='missing'").fetchone()[0], 1)

        self.assertEqual(
            self.request("/v1/health/sync", {"reconcile_since": cutoff}),
            (200, {"upserted": 0, "deleted": 2}),
        )
        self.assertEqual([row["record_id"] for row in self.request("/v1/health/records")[1]], ["old"])

    def test_invalid_batch_is_atomic(self):
        row = self.record("steps", {"count": 5})
        for body in (
            {"upserts": [row, {"record_id": "new"}]},
            {"upserts": [row], "deletions": [0]},
            {"upserts": None},
            {"upserts": [row], "reconcile_since": "invalid"},
            {"upserts": [row], "reconcile_ids": ["no-cutoff"]},
            {"upserts": [row], "reconcile_since": server.now(), "reconcile_ids": [None]},
            b'{"upserts": [], "unknown": 1e999}',
            b"invalid json",
        ):
            with self.subTest(body=body):
                self.assertEqual(self.request("/v1/health/sync", body)[0], 400)
        self.assertEqual(self.request("/v1/health/records"), (200, []))
        self.assertIsNone(self.request("/v1/health/summary")[1]["last_sync"])
        for path in ("/v1/health/summary?days=0", "/v1/health/records?limit=0", "/v1/health/records?since=x"):
            self.assertEqual(self.request(path)[0], 400)

    def test_reminder_lifecycle_and_joined_events(self):
        body = {"title": "Take a walk", "body": "Around the block", "todoist_task_id": "123", "priority": "high"}
        code, reminder = self.request("/v1/reminders", body)
        self.assertEqual(code, 201)
        self.assertTrue(reminder["persistent"])
        self.assertEqual(self.request("/v1/reminders"), (200, [reminder]))
        path = f"/v1/reminders/{reminder['id']}"
        self.assertEqual(self.request(path + "/snooze?minutes=0", method="POST")[0], 400)
        code, snoozed = self.request(path + "/snooze", {"minutes": 30})
        self.assertEqual(code, 200)
        self.assertEqual(snoozed["status"], "snoozed")
        self.assertEqual(self.request("/v1/reminders"), (200, []))
        self.assertEqual(self.request("/v1/reminders?status=snoozed"), (200, [snoozed]))
        with patch.object(server, "now", return_value=snoozed["snoozed_until"]):
            self.assertEqual(self.request("/v1/reminders")[1][0]["status"], "pending")
        self.assertEqual(self.request(path + "/snooze?minutes=120", method="POST")[0], 200)
        code, done = self.request(path + "/done", method="POST")
        self.assertEqual(code, 200)
        self.assertEqual(done["status"], "done")
        self.assertIsNone(done["snoozed_until"])
        self.assertEqual(self.request(path + "/done", method="POST"), (200, done))
        self.assertEqual(self.request(path + "/snooze", {"minutes": 30})[0], 409)
        _, events = self.request("/v1/reminders/events")
        self.assertEqual([e["action"] for e in events], ["snooze", "snooze", "done"])
        self.assertEqual([e["snooze_minutes"] for e in events], [30, 120, None])
        self.assertEqual(events[2]["title"], body["title"])
        self.assertEqual(events[2]["todoist_task_id"], "123")
        self.assertEqual(self.request(f"/v1/reminders/events?since={events[1]['created_at']}"), (200, events[2:]))

    def test_reminder_errors(self):
        for body in ({}, {"title": "foo", "priority": []}, {"title": "foo", "persistent": 1}):
            self.assertEqual(self.request("/v1/reminders", body)[0], 400)
        self.assertEqual(self.request("/v1/reminders/missing/done", method="POST")[0], 404)
        self.assertEqual(self.request("/v1/reminders?status=wrong")[0], 400)
        self.assertEqual(self.request("/v1/reminders/events?since=wrong")[0], 400)

    def test_notification_and_action_scoped_auth(self):
        self.start_server(
            token="private-test-token", ntfy_url="http://localhost:8788",
            ntfy_topic="hermes-reminders", public_url="https://titan.example",
        )
        self.assertEqual(self.request("/healthz")[0], 200)
        self.assertEqual(self.request("/v1/health/records")[0], 401)
        headers = {"Authorization": "Bearer private-test-token"}
        with patch.object(server, "urlopen") as publish:
            code, reminder = self.request("/v1/reminders", {"title": "Walk 🥾"}, headers=headers)
        self.assertEqual(code, 201)
        self.assertTrue(reminder["notification_sent"])
        notification = publish.call_args.args[0]
        self.assertEqual(notification.full_url, "http://localhost:8788/hermes-reminders")
        self.assertEqual(notification.data.decode(), "Walk 🥾")
        self.assertEqual(notification.get_header("X-tags"), "hermes-persistent")
        actions = notification.get_header("X-actions")
        self.assertNotIn("private-test-token", actions)
        specs = actions.split("; ")
        self.assertEqual(len(specs), 3)
        path = f"/v1/reminders/{reminder['id']}/snooze"
        for spec, label, suffix in zip(specs, ["Done", "Snooze 30m", "Snooze 2h"], ["/done", "/snooze?minutes=30", "/snooze?minutes=120"]):
            self.assertIn(f"http, {label}, https://titan.example/v1/reminders/{reminder['id']}{suffix}, method=POST, clear=true", spec)
        signature = {"X-Reminder-Action": specs[1].split("headers.X-Reminder-Action=")[1]}
        self.assertEqual(self.request(path + "?minutes=120", method="POST", headers=signature)[0], 401)
        self.assertEqual(self.request("/v1/health/records", headers=signature)[0], 401)
        self.assertEqual(self.request(path + "?minutes=30", method="POST", headers=signature)[0], 200)

    def test_notification_keeps_long_unicode_title_on_one_header_line(self):
        self.start_server(ntfy_url="http://localhost:8788", ntfy_topic="hermes-reminders")
        long_title = "長いタイトル🔔" * 25
        title = f"{long_title}\r\nNext line"
        with patch.object(server, "urlopen") as publish:
            code, reminder = self.request("/v1/reminders", {"title": title})
        self.assertEqual(code, 201)
        self.assertTrue(reminder["notification_sent"])
        notification = publish.call_args.args[0]
        header = notification.get_header("X-title")
        self.assertNotIn("\n", header)
        self.assertNotIn("\r", header)
        self.assertEqual(str(make_header(decode_header(header))), f"{long_title} Next line")
        self.assertEqual(notification.data.decode(), title)

    def test_notification_failure_preserves_reminder(self):
        self.start_server(ntfy_url="http://localhost:8788", ntfy_topic="hermes-reminders")
        with patch.object(server, "urlopen", side_effect=TimeoutError):
            code, reminder = self.request("/v1/reminders", {"title": "Walk", "persistent": False})
        self.assertEqual(code, 201)
        self.assertFalse(reminder["notification_sent"])
        self.assertFalse(self.request("/v1/reminders")[1][0]["persistent"])

    def test_cli_commands_and_http_error(self):
        env = {k: v for k, v in os.environ.items() if not k.startswith("HEALTH_BRIDGE_")}
        env["HEALTH_BRIDGE_URL"] = "http://127.0.0.1:0"

        def run(*args):
            return subprocess.run(
                [sys.executable, str(Path(__file__).with_name("cli.py")), "--url", self.url, *args],
                env=env, capture_output=True, text=True, timeout=3,
            )

        for args, expected in [
            (("summary", "--days", "7"), {"last_sync": None, "counts": {}, "latest": {}, "daily": {}}),
            (("records", "--type", "steps", "--since", "2026-01-01"), []),
            (("reminders", "--status", "pending"), []),
            (("events",), []),
        ]:
            result = run(*args)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(result.stdout), expected)
        result = run("remind", "--title", "Walk", "--todoist-id", "42", "--no-persistent")
        self.assertEqual(result.returncode, 0, result.stderr)
        reminder = json.loads(result.stdout)
        self.assertEqual(reminder["todoist_task_id"], "42")
        self.assertFalse(reminder["persistent"])
        error = run("summary", "--days", "0")
        self.assertEqual(error.returncode, 1)
        self.assertIn("HTTP 400", error.stderr)


if __name__ == "__main__":
    unittest.main()
