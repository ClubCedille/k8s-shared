"""Run with python3 scripts/test_tofu_plan_preview.py (no providers or credentials)."""

import json
from pathlib import Path
import subprocess
import sys
import unittest


SCRIPT = Path(__file__).with_name("tofu_plan_preview.py")
VERSION = {"type": "version", "ui": "1.2"}


def change(action, name="club", key="FAKE_PERSON", **extra):
    resource = {
        "addr": f'module.team["FAKE_MODULE"].authentik_group.{name}["{key}"]',
        "resource_type": "authentik_group",
        "resource_name": name,
        "resource_key": key,
    }
    return {
        "type": "planned_change",
        "@message": "FAKE_RAW_LINE",
        "change": {"resource": resource, "action": action, **extra},
    }


def summary(**counts):
    changes = {"operation": "plan", "add": 0, "change": 0, "remove": 0, **counts}
    return {"type": "change_summary", "changes": changes}


def run_filter(*events, suffix=""):
    stream = "".join(json.dumps(event) + "\n" for event in events) + suffix
    return subprocess.run(
        [sys.executable, "-I", SCRIPT], input=stream, text=True, capture_output=True
    )


class PreviewTest(unittest.TestCase):
    def test_only_logical_names_actions_and_counts(self):
        result = run_filter(
            VERSION,
            {"type": "diagnostic", "diagnostic": {"severity": "warning", "detail": "FAKE_WARN"}},
            change("read"),
            change("create", "new-group"),
            change("update"),
            change("update", key="FAKE_OTHER"),
            change("delete", "old"),
            change("replace", "role"),
            summary(add=2, change=2, remove=2),
            {"type": "outputs", "outputs": {"token": {"sensitive": True, "value": "FAKE_VALUE"}}},
        )
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertEqual(result.stdout, (
            "  # authentik_group.club will be updated (2 instances)\n"
            "  # authentik_group.new-group will be created\n"
            "  # authentik_group.old will be destroyed\n"
            "  # authentik_group.role will be replaced\n"
            "Plan: 0 to import, 2 to add, 2 to change, 2 to destroy.\n"
        ))

    def test_import_with_and_without_update(self):
        for action in ("import", "update"):
            with self.subTest(action=action):
                updates = int(action == "update")
                result = run_filter(
                    VERSION, change(action, importing={"id": "FAKE_ID"}),
                    summary(**{"import": 1, "change": updates}),
                )
                self.assertEqual((result.returncode, result.stderr), (0, ""))
                self.assertEqual(result.stdout, (
                    "  # authentik_group.club will be imported\n"
                    + "  # authentik_group.club will be updated\n" * updates
                    + f"Plan: 1 to import, 0 to add, {updates} to change, 0 to destroy.\n"
                ))

    def test_no_changes(self):
        result = run_filter(VERSION, summary())
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertEqual(result.stdout, "Plan: 0 to import, 0 to add, 0 to change, 0 to destroy.\n")

    def test_truncated_json_after_valid_summary(self):
        result = run_filter(VERSION, summary(), suffix='{"type":"FAKE_TRUNCATED')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertNotIn("FAKE", result.stderr)

    def test_invalid_or_incomplete_stream_never_prints_a_partial_plan(self):
        for events in (
            [], [summary()], [VERSION, change("create")],
            [{"type": "version", "ui": "2.0"}, summary()],
            [VERSION, summary(), {"type": "log", "@level": "error", "@message": "FAKE"}],
            [VERSION, summary(add=1)], [VERSION, summary(change=False)],
            [VERSION, summary(operation="apply")], [VERSION, summary(), summary()],
            [VERSION, summary(), change("create")],
            [VERSION, change("FAKE_ACTION"), summary()],
            [VERSION, change("create", 'club["FAKE_KEY"]'), summary(add=1)],
            [VERSION, change("create", "club\n::warning::FAKE"), summary(add=1)],
            [VERSION, summary(), {"type": "diagnostic", "diagnostic": {
                "severity": "error", "detail": "FAKE_ERROR",
            }}],
        ):
            with self.subTest(events=events):
                result = run_filter(*events)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertEqual(result.stderr, "Invalid or incomplete OpenTofu plan.\n")


if __name__ == "__main__":
    unittest.main()
