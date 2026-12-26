import argparse
import json
import os
import sys
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen


DEFAULT_URL = "https://titan.taildcacd.ts.net:8443"


def request(url, path, *, query=None, data=None):
    if query:
        suffix = urlencode({key: value for key, value in query.items() if value is not None})
        if suffix:
            path += f"?{suffix}"
    headers = {"Accept": "application/json"}
    token_file = os.getenv("HEALTH_BRIDGE_TOKEN_FILE")
    if token_file:
        with open(token_file, encoding="utf-8") as file:
            token = file.read().strip()
    else:
        token = os.getenv("HEALTH_BRIDGE_TOKEN", "").strip()
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if data is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(data).encode()
    with urlopen(Request(url.rstrip("/") + path, headers=headers, data=data), timeout=15) as response:
        return json.load(response)


def main(argv=None):
    parser = argparse.ArgumentParser(prog="health-bridge-cli")
    parser.add_argument("--url", default=os.getenv("HEALTH_BRIDGE_URL") or DEFAULT_URL)
    commands = parser.add_subparsers(dest="command", required=True)
    summary = commands.add_parser("summary")
    summary.add_argument("--days", type=int, default=7)
    records = commands.add_parser("records")
    records.add_argument("--type")
    records.add_argument("--since")
    records.add_argument("--limit", type=int, default=50)
    remind = commands.add_parser("remind")
    remind.add_argument("--title", required=True)
    remind.add_argument("--body")
    remind.add_argument("--todoist-id")
    remind.add_argument("--priority", default="default")
    remind.add_argument("--no-persistent", dest="persistent", action="store_false")
    reminders = commands.add_parser("reminders")
    reminders.add_argument("--status", default="pending")
    events = commands.add_parser("events")
    events.add_argument("--since")
    args = parser.parse_args(argv)

    try:
        if args.command == "summary":
            result = request(args.url, "/v1/health/summary", query={"days": args.days})
        elif args.command == "records":
            result = request(
                args.url, "/v1/health/records",
                query={"type": args.type, "since": args.since, "limit": args.limit},
            )
        elif args.command == "remind":
            result = request(
                args.url, "/v1/reminders",
                data={
                    "title": args.title, "body": args.body, "todoist_task_id": args.todoist_id,
                    "priority": args.priority, "persistent": args.persistent,
                },
            )
        elif args.command == "reminders":
            result = request(args.url, "/v1/reminders", query={"status": args.status})
        else:
            result = request(args.url, "/v1/reminders/events", query={"since": args.since})
    except HTTPError as exc:
        with exc:
            try:
                detail = json.load(exc).get("error")
            except (ValueError, AttributeError):
                detail = None
        print(f"health-bridge-cli: HTTP {exc.code}: {detail or exc.reason}", file=sys.stderr)
        return 1
    except (OSError, URLError, ValueError) as exc:
        print(f"health-bridge-cli: {exc}", file=sys.stderr)
        return 1

    print(json.dumps(result, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
