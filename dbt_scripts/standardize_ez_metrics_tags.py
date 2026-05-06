"""Standardize ez_<protocol>_metrics YAML tags for search-precision (huntress#1231).

Adds a `config.tags` block carrying [production, <protocol>, daily, aggregate]
to every `models/projects/<protocol>/core/__<protocol>__schema.yml` entry under
`name: ez_<protocol>_metrics` that doesn't already have one. The `*_ez_metrics`
class tag (chain/equities/dat/ez) lives in the model's SQL config and is left
alone — that distinction is intentional per CLAUDE.md (Dagster ordering).

Idempotent: re-running is a no-op once standardized.

Skips:
- Models whose schema.yml file is missing entirely (filed separately).
- Models that lack a YAML entry under their schema.yml (filed separately).
- Models that already have a model-level `config:` block (preserves whatever's there).

Usage:
    python dbt_scripts/standardize_ez_metrics_tags.py [--dry-run]
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

REQUIRED_TAGS = ["production", "{protocol}", "daily", "aggregate"]
PROJECTS_ROOT = Path("models/projects")


def find_model_entry(lines: list[str], model_name: str) -> tuple[int, int] | None:
    """Return (start_line, indent_spaces) for `- name: <model_name>` block.

    The block runs from the matching `- name:` line until the next sibling
    `- name:` line or end-of-file. Returns None if no entry is found.
    """
    pattern = re.compile(rf"^(\s*)- name:\s+{re.escape(model_name)}\s*$")
    for i, line in enumerate(lines):
        m = pattern.match(line)
        if m:
            return i, len(m.group(1))
    return None


def has_model_level_config(lines: list[str], start: int, base_indent: int) -> bool:
    """Check if the model entry at `start` already has a top-level `config:` key.

    Walks forward from start+1 until indent <= base_indent (next sibling) or
    a key at exactly base_indent+2 named `config:` is found.
    """
    expected_indent = base_indent + 2
    for line in lines[start + 1 :]:
        stripped = line.rstrip()
        if not stripped:
            continue
        leading = len(line) - len(line.lstrip(" "))
        if leading <= base_indent and stripped.lstrip().startswith("- "):
            return False
        if leading == expected_indent and stripped.lstrip().startswith("config:"):
            return True
        if leading < expected_indent:
            return False
    return False


def find_description_line(lines: list[str], start: int, base_indent: int) -> int | None:
    """Return the index of the `description:` line under the model entry, or None."""
    expected_indent = base_indent + 2
    for i in range(start + 1, len(lines)):
        line = lines[i].rstrip()
        if not line:
            continue
        leading = len(lines[i]) - len(lines[i].lstrip(" "))
        if leading <= base_indent and lines[i].lstrip().startswith("- "):
            return None
        if leading == expected_indent and lines[i].lstrip().startswith("description:"):
            return i
    return None


def standardize_one(yml_path: Path, protocol: str, dry_run: bool) -> str:
    """Apply the standardization to one schema.yml file. Returns a status string."""
    if not yml_path.exists():
        return f"missing-file:{yml_path}"

    text = yml_path.read_text()
    lines = text.splitlines(keepends=True)

    model_name = f"ez_{protocol}_metrics"
    found = find_model_entry(lines, model_name)
    if not found:
        return f"missing-entry:{model_name}"

    start, base_indent = found
    if has_model_level_config(lines, start, base_indent):
        return f"already-has-config:{model_name}"

    desc_idx = find_description_line(lines, start, base_indent)
    insert_after = desc_idx if desc_idx is not None else start

    indent = " " * (base_indent + 2)
    tag_indent = " " * (base_indent + 4)
    tags_repr = ", ".join(f'"{t.format(protocol=protocol)}"' for t in REQUIRED_TAGS)
    insertion = f"{indent}config:\n{tag_indent}tags: [{tags_repr}]\n"
    new_lines = lines[: insert_after + 1] + [insertion] + lines[insert_after + 1 :]
    new_text = "".join(new_lines)

    if not dry_run:
        yml_path.write_text(new_text)
    return f"updated:{model_name}"


def main() -> int:
    dry_run = "--dry-run" in sys.argv
    counts: dict[str, int] = {}
    updated: list[str] = []

    for proto_dir in sorted(PROJECTS_ROOT.iterdir()):
        if not proto_dir.is_dir():
            continue
        protocol = proto_dir.name
        sql_path = proto_dir / "core" / f"ez_{protocol}_metrics.sql"
        yml_path = proto_dir / "core" / f"__{protocol}__schema.yml"
        if not sql_path.exists():
            continue
        status = standardize_one(yml_path, protocol, dry_run)
        bucket = status.split(":", 1)[0]
        counts[bucket] = counts.get(bucket, 0) + 1
        if bucket == "updated":
            updated.append(protocol)

    print("=== summary ===")
    for k in sorted(counts):
        print(f"  {k}: {counts[k]}")
    if updated:
        print(f"=== updated ({len(updated)}) ===")
        print(", ".join(updated[:50]) + (" ..." if len(updated) > 50 else ""))
    print(f"dry_run={dry_run}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
