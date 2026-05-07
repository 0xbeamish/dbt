#!/usr/bin/env python3
"""
Assert that the Quality Hub threshold YAML and its dbt_project.yml mirror match.

The Quality Hub threshold config lives in two places:
  1. nextgen_dbt/contracts/validation_thresholds.yml — canonical hub-app surface
     (read by the artemis-quality-hub app via raw GitHub fetch).
  2. nextgen_dbt/dbt_project.yml — `vars.validation_thresholds` mirror that the
     dbt macros (read_validation_threshold, build_threshold_case_expr,
     rank_source_priority) read at compile time.

Reason for duplication: dbt has no compile-time file loader (no `load_file`
builtin, `modules.os` is not exposed, neither dbt-utils nor dbt-expectations
ship a YAML loader). Until a custom loader is built, threshold values must
mirror in both files. Drift between the two = silent disagreement between
dbt-test-side alerts and hub-app-side renders.

Run as a pre-commit hook or CI check on PRs touching either file.

Exit code 0 if synchronized; non-zero with a diff summary otherwise.
"""

from __future__ import annotations

import sys
from pathlib import Path

import yaml


REPO_ROOT = Path(__file__).resolve().parent.parent
YAML_PATH = REPO_ROOT / "nextgen_dbt" / "contracts" / "validation_thresholds.yml"
PROJECT_YML_PATH = REPO_ROOT / "nextgen_dbt" / "dbt_project.yml"


def main() -> int:
    if not YAML_PATH.exists():
        print(f"ERROR: {YAML_PATH} not found", file=sys.stderr)
        return 2
    if not PROJECT_YML_PATH.exists():
        print(f"ERROR: {PROJECT_YML_PATH} not found", file=sys.stderr)
        return 2

    canonical = yaml.safe_load(YAML_PATH.read_text())
    project = yaml.safe_load(PROJECT_YML_PATH.read_text())

    mirror = (project or {}).get("vars", {}).get("validation_thresholds")
    if mirror is None:
        print(
            f"ERROR: dbt_project.yml does not define vars.validation_thresholds.\n"
            f"  Either add the mirror or remove {YAML_PATH.name} entirely.",
            file=sys.stderr,
        )
        return 1

    if canonical == mirror:
        print(
            f"OK — validation_thresholds in sync between\n"
            f"  {YAML_PATH.relative_to(REPO_ROOT)}\n"
            f"  {PROJECT_YML_PATH.relative_to(REPO_ROOT)} (vars.validation_thresholds)"
        )
        return 0

    print(
        f"DRIFT — validation_thresholds differ between the canonical YAML and the dbt_project.yml mirror.\n"
        f"  Canonical: {YAML_PATH.relative_to(REPO_ROOT)}\n"
        f"  Mirror:    {PROJECT_YML_PATH.relative_to(REPO_ROOT)} (vars.validation_thresholds)\n"
        f"\nFix: edit both files together until a unified loader lands.",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())
