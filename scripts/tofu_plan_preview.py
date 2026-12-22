"""Convert tofu plan -json events to the text subset used by tofu-plan-summary."""

import json
import re
import sys
from collections import Counter


IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_-]*")
# A replacement contributes to both add and remove in change_summary.
ACTIONS = {
    "create": ("will be created", ("add",)),
    "update": ("will be updated", ("change",)),
    "delete": ("will be destroyed", ("remove",)),
    "replace": ("will be replaced", ("add", "remove")),
    "import": ("will be imported", ("import",)),
    "move": ("will be moved", ()),
    "remove": ("will be removed from state", ("forget",)),
}


def record_change(change, totals, resources):
    action = change["action"]
    resource = change["resource"]
    kind, name = resource["resource_type"], resource["resource_name"]
    if not IDENTIFIER.fullmatch(kind) or not IDENTIFIER.fullmatch(name):
        raise ValueError

    # An import followed by an update is a single event with action "update".
    actions = [] if action in ("noop", "read") else [action]
    if action != "import" and change.get("importing") is not None:
        actions.append("import")
    for item in actions:
        label, counters = ACTIONS[item]
        totals.update(counters)
        resources[f"  # {kind}.{name} {label}"] += 1


def preview(lines):
    events = map(json.loads, lines)
    version = next(events)
    if version["type"] != "version" or not re.fullmatch(r"1\.\d+(\.\d+)?", version["ui"]):
        raise ValueError
    if version.get("@level") == "error":
        raise ValueError

    totals = Counter()
    resources = Counter()
    summary = None
    for event in events:
        kind = event["type"]
        if not isinstance(kind, str) or not kind or kind == "version":
            raise ValueError
        if event.get("@level") == "error":
            raise ValueError
        if kind == "diagnostic" and event["diagnostic"]["severity"] != "warning":
            raise ValueError
        if kind == "planned_change":
            if summary is not None:
                raise ValueError
            record_change(event["change"], totals, resources)
        elif kind == "change_summary":
            if summary is not None:
                raise ValueError
            summary = event["changes"]
            if summary["operation"] != "plan":
                raise ValueError

    # Outputs and diagnostics may follow the summary. Validate through EOF.
    if summary is None:
        raise ValueError
    # Older UI versions omit the optional import and forget counters.
    summary.setdefault("import", 0)
    summary.setdefault("forget", 0)
    for key in ("add", "change", "remove", "import", "forget"):
        count = summary[key]
        if type(count) is not int or count != totals[key]:
            raise ValueError

    details = [
        f"{line} ({count} instances)" if count > 1 else line
        for line, count in sorted(resources.items())
    ]
    details.append(
        f"Plan: {totals['import']} to import, {totals['add']} to add, "
        f"{totals['change']} to change, {totals['remove']} to destroy."
    )
    return "\n".join(details)


if __name__ == "__main__":
    try:
        print(preview(sys.stdin))
    except (AttributeError, KeyError, StopIteration, TypeError, ValueError, RecursionError):
        # Never include the offending input or exception text in CI logs.
        sys.exit("Invalid or incomplete OpenTofu plan.")
