#!/usr/bin/env python3
"""
One-shot script to fix dbt deprecation warnings in schema YAML files.

Fixes:
- Category 1 (PropertyMovedToConfigDeprecation): Moves column-level tags: under config:
- Category 3 (CustomTopLevelKeyDeprecation): Removes column_definitions: custom top-level key,
  inlining resolved column definitions directly into each model's columns list.

Usage:
    python dbt_scripts/fix_deprecation_warnings.py [--dry-run]
"""
import json
import yaml
import sys
from pathlib import Path


class QuotedStr(str):
    """String subclass that yaml.dump will render with double quotes."""
    pass


def _quoted_str_representer(dumper, data):
    return dumper.represent_scalar("tag:yaml.org,2002:str", data, style='"')


class CleanDumper(yaml.SafeDumper):
    """Custom YAML dumper that double-quotes QuotedStr values."""
    pass


CleanDumper.add_representer(QuotedStr, _quoted_str_representer)


def _wrap_descriptions(obj):
    """Recursively wrap 'description' string values in QuotedStr for double-quoting."""
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k == "description" and isinstance(v, str):
                obj[k] = QuotedStr(v)
            else:
                _wrap_descriptions(v)
    elif isinstance(obj, list):
        for item in obj:
            _wrap_descriptions(item)


def _order_column_keys(col):
    """Return a new dict with column keys in canonical order."""
    if not isinstance(col, dict):
        return col
    ordered = {}
    for key in ("name", "description", "config", "tests"):
        if key in col:
            ordered[key] = col[key]
    for key in col:
        if key not in ordered:
            ordered[key] = col[key]
    return ordered


def transform_file(filepath, dry_run=False):
    """
    Transform a single schema YAML file.
    Returns (changed: bool, error: str|None).
    """
    content = filepath.read_text()

    # Quick check — skip files without column_definitions
    if "column_definitions:" not in content:
        return False, None

    try:
        data = yaml.safe_load(content)
    except yaml.YAMLError as e:
        return False, f"YAML parse error: {e}"

    if data is None:
        return False, None

    # JSON round-trip to break shared object references from anchor resolution.
    # yaml.safe_load shares Python objects for anchored values; deepcopy preserves
    # that sharing. JSON serialization creates fully independent objects.
    data = json.loads(json.dumps(data))

    changed = False

    # --- Category 3: Remove column_definitions top-level key ---
    if "column_definitions" in data:
        del data["column_definitions"]
        changed = True

    # --- Category 1: Move column-level tags under config ---
    for model in data.get("models", []):
        for i, col in enumerate(model.get("columns", [])):
            if not isinstance(col, dict):
                continue
            if "tags" in col:
                tags = col.pop("tags")
                col.setdefault("config", {})["tags"] = tags
                changed = True
            model["columns"][i] = _order_column_keys(col)

    if not changed:
        return False, None

    if dry_run:
        return True, None

    # Prepare for clean output
    _wrap_descriptions(data)

    output = yaml.dump(
        data,
        Dumper=CleanDumper,
        default_flow_style=False,
        sort_keys=False,
        allow_unicode=True,
        width=120,
    )
    filepath.write_text(output)
    return True, None


def main():
    dry_run = "--dry-run" in sys.argv

    dbt_root = Path(__file__).resolve().parent.parent
    models_dir = dbt_root / "models"

    if not models_dir.is_dir():
        print(f"ERROR: models directory not found at {models_dir}")
        sys.exit(1)

    # Find all YAML files under models/
    targets = sorted(models_dir.rglob("*.yml"))
    print(f"Scanning {len(targets)} YAML files under models/...")

    transformed = 0
    skipped = 0
    errors = []

    for filepath in targets:
        changed, err = transform_file(filepath, dry_run=dry_run)
        if err:
            errors.append((filepath, err))
            print(f"  ERROR: {filepath.relative_to(dbt_root)}: {err}")
        elif changed:
            transformed += 1
            print(f"  {'[DRY RUN] ' if dry_run else ''}OK: {filepath.relative_to(dbt_root)}")
        else:
            skipped += 1

    print(f"\nResults:")
    print(f"  Transformed: {transformed}")
    print(f"  Skipped (no column_definitions): {skipped}")
    print(f"  Errors: {len(errors)}")

    if errors:
        print("\nErrors:")
        for path, err in errors:
            print(f"  {path.relative_to(dbt_root)}: {err}")
        sys.exit(1)

    # --- Validation pass ---
    if not dry_run and transformed > 0:
        print("\nValidation pass...")
        validation_errors = []
        for filepath in targets:
            try:
                with open(filepath) as f:
                    data = yaml.safe_load(f)
                if data is None:
                    continue
                # Check no column_definitions remain
                if "column_definitions" in (data or {}):
                    validation_errors.append(
                        (filepath, "column_definitions still present")
                    )
                # Check no bare column-level tags
                for model in (data or {}).get("models", []):
                    for col in model.get("columns", []):
                        if isinstance(col, dict) and "tags" in col:
                            validation_errors.append(
                                (filepath, f"bare tags on column {col.get('name')}")
                            )
            except Exception as e:
                validation_errors.append((filepath, f"parse error: {e}"))

        if validation_errors:
            print(f"  FAILED — {len(validation_errors)} issues:")
            for path, issue in validation_errors:
                print(f"    {path.relative_to(dbt_root)}: {issue}")
            sys.exit(1)
        else:
            print("  All files valid.")


if __name__ == "__main__":
    main()
