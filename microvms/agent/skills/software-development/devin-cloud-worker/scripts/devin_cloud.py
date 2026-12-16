#!/usr/bin/env python3
"""Small stdlib-only client for xavier's Devin Cloud handoffs."""

import argparse
import json
import os
import sys
import urllib.error
import urllib.request

API_BASE = "https://api.devin.ai/v3"
DEFAULT_REPO = "XV1R/nix-config"
MAX_PROMPT_CHARS = 30_000

SESSION_FIELDS = [
    "session_id",
    "devin_id",
    "url",
    "title",
    "status",
    "status_detail",
    "pull_requests",
    "pull_request_url",
    "pr_url",
    "structured_output",
    "created_at",
    "updated_at",
    "acus_consumed",
    "devin_mode",
]

STRUCTURED_OUTPUT_SCHEMA = {
    "type": "object",
    "properties": {
        "summary": {"type": "string"},
        "validation": {"type": "array", "items": {"type": "string"}},
        "pr_url": {"type": ["string", "null"]},
        "branch": {"type": ["string", "null"]},
        "blockers": {"type": "array", "items": {"type": "string"}},
        "needs_human": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["summary", "validation", "blockers", "needs_human"],
    "additionalProperties": False,
}


def fail(message):
    raise SystemExit(f"devin-cloud: error: {message}")


def token():
    value = os.environ.get("DEVIN_API_KEY", "")
    if not value:
        fail(
            "DEVIN_API_KEY is not available to Hermes; "
            "xavier must add devin_api_key through sops and redeploy titan"
        )
    return value


def request(method, path, payload=None):
    secret = token()
    data = None if payload is None else json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        API_BASE + path,
        data=data,
        method=method,
        headers={
            "Authorization": f"Bearer {secret}",
            "Accept": "application/json",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            body = response.read().decode("utf-8")
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")[:2000]
        body = body.replace(secret, "<redacted>")
        fail(f"Devin API returned HTTP {exc.code}: {body}")
    except urllib.error.URLError as exc:
        fail(f"cannot reach the Devin API: {exc.reason}")
    if not body:
        return {}
    try:
        return json.loads(body)
    except json.JSONDecodeError:
        fail("Devin API returned non-JSON output")


def org_id():
    configured = os.environ.get("DEVIN_ORG_ID", "")
    if configured:
        return configured
    identity = request("GET", "/self")
    for key in ("devin_sessions_org_id", "org_id"):
        value = identity.get(key)
        if value:
            return value
    fail(
        "the credential is valid, but no Devin Sessions organization was reported; "
        "set DEVIN_ORG_ID explicitly"
    )


def normalize_devin_id(value):
    return value if value.startswith("devin-") else f"devin-{value}"


def summarize_session(data):
    result = {key: data[key] for key in SESSION_FIELDS if key in data}
    if "session_id" not in result and "devin_id" in result:
        result["session_id"] = result["devin_id"]
    return result


def print_json(data):
    json.dump(data, sys.stdout, indent=2, sort_keys=True)
    sys.stdout.write("\n")


def command_self(_args):
    identity = request("GET", "/self")
    allowed = {
        "principal_type",
        "user_name",
        "service_user_name",
        "org_id",
        "devin_sessions_org_id",
        "primary_billing_org_id",
    }
    print_json({key: value for key, value in identity.items() if key in allowed})


def command_create(args):
    with open(args.prompt_file, encoding="utf-8") as handle:
        prompt = handle.read()
    if not prompt.strip():
        fail("prompt file is empty")
    if len(prompt) > MAX_PROMPT_CHARS:
        fail(f"prompt is {len(prompt)} characters; the API maximum is {MAX_PROMPT_CHARS}")

    payload = {
        "prompt": prompt,
        "repos": [args.repo],
        "devin_mode": args.mode,
        "max_acu_limit": args.max_acu_limit,
        "memory_enabled": args.memory,
        "resumable": True,
        "secret_ids": [],
        "knowledge_ids": [],
        "structured_output_schema": STRUCTURED_OUTPUT_SCHEMA,
        "structured_output_required": True,
    }
    if args.title:
        payload["title"] = args.title

    created = request("POST", f"/organizations/{org_id()}/sessions", payload)
    print_json(summarize_session(created) or created)


def command_status(args):
    devin_id = normalize_devin_id(args.devin_id)
    data = request("GET", f"/organizations/{org_id()}/sessions/{devin_id}")
    print_json(summarize_session(data))


def command_message(args):
    if args.message_file:
        with open(args.message_file, encoding="utf-8") as handle:
            message = handle.read()
    else:
        message = args.message
    if not message.strip():
        fail("follow-up message is empty")
    devin_id = normalize_devin_id(args.devin_id)
    data = request(
        "POST",
        f"/organizations/{org_id()}/sessions/{devin_id}/messages",
        {"message": message},
    )
    print_json(summarize_session(data))


def build_parser():
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    self_parser = subparsers.add_parser("self", help="show redacted credential identity")
    self_parser.set_defaults(func=command_self)

    create = subparsers.add_parser("create", help="create a Devin Cloud session")
    create.add_argument("--prompt-file", required=True)
    create.add_argument("--repo", default=DEFAULT_REPO)
    create.add_argument("--mode", default="lite", choices=["lite", "normal", "fast", "ultra", "fusion"])
    create.add_argument("--max-acu-limit", type=int, default=5)
    create.add_argument("--title")
    create.add_argument(
        "--memory",
        action="store_true",
        help="allow Devin memory; disabled by default because Hermes owns personal memory",
    )
    create.set_defaults(func=command_create)

    status = subparsers.add_parser("status", help="get a session summary")
    status.add_argument("devin_id")
    status.set_defaults(func=command_status)

    message = subparsers.add_parser("message", help="send a follow-up to a session")
    message.add_argument("devin_id")
    source = message.add_mutually_exclusive_group(required=True)
    source.add_argument("--message")
    source.add_argument("--message-file")
    message.set_defaults(func=command_message)

    return parser


def main():
    args = build_parser().parse_args()
    if getattr(args, "max_acu_limit", 1) is not None and getattr(args, "max_acu_limit", 1) <= 0:
        fail("--max-acu-limit must be positive")
    args.func(args)


if __name__ == "__main__":
    main()
