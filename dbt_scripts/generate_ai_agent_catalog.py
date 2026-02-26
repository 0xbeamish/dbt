#!/usr/bin/env python3
"""
Generate a YAML catalog of all dbt models tagged with 'ai_agent_enabled'.

Reads manifest.json from both legacy (dbt/) and nextgen (nextgen_dbt/) projects,
extracts model metadata (database, schema, table, description, columns), and
writes a grouped YAML catalog organized by category.

Usage:
    # Full grouped catalog (using existing manifests):
    python dbt_scripts/generate_ai_agent_catalog.py

    # Slim catalog (names + FQN + descriptions only):
    python dbt_scripts/generate_ai_agent_catalog.py --slim

    # Both catalogs:
    python dbt_scripts/generate_ai_agent_catalog.py --all

    # Re-parse projects first:
    python dbt_scripts/generate_ai_agent_catalog.py --parse

    # Custom manifest paths (for CI):
    python dbt_scripts/generate_ai_agent_catalog.py --all \
        --manifest-legacy path/to/legacy/manifest.json \
        --manifest-nextgen path/to/nextgen/manifest.json \
        -o output_dir/
"""

import argparse
import json
import subprocess
import sys
from collections import Counter
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).resolve().parent.parent
LEGACY_DIR = REPO_ROOT
NEXTGEN_DIR = REPO_ROOT / "nextgen_dbt"

TAG = "ai_agent_enabled"
DEFAULT_OUTPUT = REPO_ROOT / "ai_agent_catalog.yml"
DEFAULT_SLIM_OUTPUT = REPO_ROOT / "ai_agent_catalog_slim.yml"

# --- Category classification ---

CATEGORY_ORDER = [
    "Stablecoin Tables",
    "Flows Tables",
    "Equities Tables",
    "Asset Tables",
]

CATEGORY_DESCRIPTIONS = {
    "Stablecoin Tables": "Stablecoin datahub tables: daily breakdowns of stablecoin activity by address and chain",
    "Flows Tables": "Aggregated daily cross-chain bridge flow volumes",
    "Equities Tables": "Traditional equity data: financials, estimates, pricing",
    "Asset Tables": "Crypto and equities protocol/chain metrics (ez_metrics), data hubs",
}

STABLECOIN_DATAHUB_MODELS = {
    "agg_daily_stablecoin_breakdown_datahub",
    "agg_daily_stablecoin_breakdown_with_labels",
}

FLOWS_MODELS = {
    "ez_aggregated_bridge_flows",
}


def classify_model(model: dict) -> str:
    """Classify a model into one of the 4 categories."""
    name = model["name"]

    # 1. Stablecoin datahub tables (the 2 agg breakdown tables)
    if name in STABLECOIN_DATAHUB_MODELS:
        return "Stablecoin Tables"

    # 2. Flows: aggregated bridge flows table
    if name in FLOWS_MODELS:
        return "Flows Tables"

    # 3. Equities: everything from nextgen_dbt
    if "nextgen" in model["project"]:
        return "Equities Tables"

    # 4. Everything else (ez_metrics, ez_metrics_by_*, datahubs, etc.)
    return "Asset Tables"


# --- dbt project helpers ---


def parse_project(project_dir: Path):
    """Run dbt parse in the given project directory."""
    print(f"  Parsing {project_dir.name}...", flush=True)
    result = subprocess.run(
        ["dbt", "parse"],
        cwd=project_dir,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        print(f"  WARNING: dbt parse failed in {project_dir}:", file=sys.stderr)
        print(result.stderr[:500], file=sys.stderr)


def load_manifest(manifest_path: Path) -> dict:
    """Load manifest.json from the given path."""
    if not manifest_path.exists():
        print(f"  WARNING: {manifest_path} not found. Run with --parse or `dbt parse` first.", file=sys.stderr)
        return {}
    with open(manifest_path) as f:
        return json.load(f)


def extract_models(manifest: dict, project_label: str) -> list[dict]:
    """Extract ai_agent_enabled models from a manifest."""
    models = []
    for node_id, node in manifest.get("nodes", {}).items():
        if node.get("resource_type") != "model":
            continue
        if TAG not in node.get("tags", []):
            continue

        # Build column list — only include columns that have descriptions
        columns = {}
        for col_name, col in node.get("columns", {}).items():
            desc = col.get("description", "").strip()
            if desc:
                columns[col_name] = desc

        # Resolve the fully-qualified table name.
        # Use the schema as-is from the manifest (e.g. PROD_core, EZ_METRICS)
        # since that's the actual Snowflake schema name.
        database = (node.get("database") or "").upper()
        schema = (node.get("schema") or "").upper()
        alias = node.get("alias") or node.get("name")

        models.append({
            "name": node["name"],
            "project": project_label,
            "fqn": f"{database}.{schema}.{alias.upper()}",
            "database": database,
            "schema": schema,
            "table": alias.upper(),
            "description": (node.get("description") or "").strip(),
            "columns": columns,
        })

    return models


# --- YAML output ---


def _model_to_dict(m: dict, slim: bool) -> dict:
    """Build the YAML-serializable dict for a single model."""
    entry = {}
    entry["fqn"] = m["fqn"]
    if m["description"]:
        entry["description"] = m["description"]
    if not slim and m["columns"]:
        entry["columns"] = dict(m["columns"])
    return entry


def write_yaml(models: list[dict], output_path: Path, slim: bool = False):
    """Write models to a grouped YAML file."""
    # Group by category (plain dicts preserve insertion order in Python 3.7+)
    by_category = {cat: [] for cat in CATEGORY_ORDER}
    for m in sorted(models, key=lambda x: x["name"]):
        cat = m.get("category", "Asset Tables")
        by_category[cat].append(m)

    header = (
        f"# Auto-generated catalog of ai_agent_enabled dbt models\n"
        f"# Regenerate: python dbt_scripts/generate_ai_agent_catalog.py"
        f"{' --slim' if slim else ''}\n"
        f"#\n"
        f"# Total models: {len(models)}\n"
    )

    sections = []
    for cat in CATEGORY_ORDER:
        cat_models = by_category[cat]
        if not cat_models:
            continue

        separator = "=" * 60
        section_header = (
            f"\n# {separator}\n"
            f"# {cat.upper()} ({len(cat_models)} models)\n"
            f"# {CATEGORY_DESCRIPTIONS[cat]}\n"
            f"# {separator}\n"
        )

        section_data = {}
        for m in cat_models:
            section_data[m["name"]] = _model_to_dict(m, slim)

        section_yaml = yaml.dump(
            section_data,
            default_flow_style=False,
            sort_keys=False,
            allow_unicode=True,
            width=200,
        )
        sections.append(section_header + "\n" + section_yaml)

    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(header + "".join(sections))
    label = "slim " if slim else ""
    print(f"Wrote {len(models)} models to {label}{output_path}")


def main():
    parser = argparse.ArgumentParser(description="Generate AI agent catalog from dbt manifests")
    parser.add_argument("--parse", action="store_true", help="Run dbt parse in both projects first")
    parser.add_argument("-o", "--output", type=Path, default=None,
                        help="Output path (file for single mode, directory for --all)")
    parser.add_argument("--slim", action="store_true",
                        help="Output slim catalog (names + FQN + descriptions only)")
    parser.add_argument("--all", action="store_true",
                        help="Generate both full and slim catalogs")
    parser.add_argument("--manifest-legacy", type=Path, default=None,
                        help="Path to legacy manifest.json (default: target/manifest.json)")
    parser.add_argument("--manifest-nextgen", type=Path, default=None,
                        help="Path to nextgen manifest.json (default: nextgen_dbt/target/manifest.json)")
    parser.add_argument("--manifest-dir", type=Path, default=None,
                        help="Directory to auto-discover manifest.json files in subdirs (for CI)")
    args = parser.parse_args()

    if args.parse:
        print("Parsing dbt projects...")
        parse_project(LEGACY_DIR)
        parse_project(NEXTGEN_DIR)

    print("Loading manifests...")
    all_models = []

    if args.manifest_dir:
        # Auto-discover manifests from subdirectories (e.g. artifacts/manifest-root/manifest.json)
        for manifest_path in sorted(args.manifest_dir.glob("*/manifest.json")):
            label = manifest_path.parent.name.removeprefix("manifest-")
            manifest = load_manifest(manifest_path)
            if manifest:
                models = extract_models(manifest, label)
                print(f"  {label}: {len(models)} models tagged '{TAG}'")
                all_models.extend(models)
    else:
        # Explicit paths (local dev)
        legacy_path = args.manifest_legacy or (LEGACY_DIR / "target" / "manifest.json")
        nextgen_path = args.manifest_nextgen or (NEXTGEN_DIR / "target" / "manifest.json")

        legacy_manifest = load_manifest(legacy_path)
        if legacy_manifest:
            legacy_models = extract_models(legacy_manifest, "legacy")
            print(f"  legacy: {len(legacy_models)} models tagged '{TAG}'")
            all_models.extend(legacy_models)

        nextgen_manifest = load_manifest(nextgen_path)
        if nextgen_manifest:
            nextgen_models = extract_models(nextgen_manifest, "nextgen")
            print(f"  nextgen: {len(nextgen_models)} models tagged '{TAG}'")
            all_models.extend(nextgen_models)

    if not all_models:
        print(f"WARNING: No models found with tag '{TAG}'. Emitting empty catalog.", file=sys.stderr)

    # Classify models into categories
    for m in all_models:
        m["category"] = classify_model(m)

    # Print category summary
    counts = Counter(m["category"] for m in all_models)
    for cat in CATEGORY_ORDER:
        print(f"  {cat}: {counts.get(cat, 0)} models")

    # Write output
    if args.all:
        output_dir = args.output or REPO_ROOT
        output_dir.mkdir(parents=True, exist_ok=True)
        write_yaml(all_models, output_dir / "ai_agent_catalog.yml", slim=False)
        write_yaml(all_models, output_dir / "ai_agent_catalog_slim.yml", slim=True)
    elif args.slim:
        output = args.output or DEFAULT_SLIM_OUTPUT
        write_yaml(all_models, output, slim=True)
    else:
        output = args.output or DEFAULT_OUTPUT
        write_yaml(all_models, output, slim=False)


if __name__ == "__main__":
    main()
