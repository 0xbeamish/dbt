#!/usr/bin/env python3
"""
export_protocol_contracts_token_relationships_seed.py — Phase 2 migration script.

Reads `gold_protocol_contracts` from Snowflake and emits the crosswalk seed CSV
`protocol_contracts_token_relationships_seed.csv` with one row per existing
non-NULL `parent_contract_address` linkage, mapped to the iteration #4
relationship_type vocabulary.

Idempotency: the output CSV is committed to the repo + loaded by `dbt seed`.
Re-running this script against the same dim state produces byte-identical output
(ORDER BY natural-key on the SELECT). Subsequent `dbt seed --full-refresh`
invocations REPLACE the target table from the CSV — idempotent by construction
per Chris's reframe of design-doc Blocker 3 (Phase 2 is seed-based, not a
runtime SQL INSERT migration).

Mapping (per design doc §7.2 + §11):

  protocol_contracts.contract_type     →   crosswalk relationship_type
  -----------------------------------       ---------------------------------
  treasury                                  token_issuer_held
  premint                                   token_issuer_held
  pegkeeper / peg_stability_mechanism       token_issuer_held *
  bridge                                    token_bridge_lock

  *  pegkeeper / peg_stability_mechanism rows are issuer-controlled supply
     (Tether precedent, ratified per Chris Option B umbrella naming —
     pegkeeper subsumed under peg_stability_mechanism).
     The per-pair MakerDAO USDC PSM exception (token_collateral_circulating)
     is handled OUTSIDE this auto-migration via the manually-authored
     starter rows (see STARTER_ROWS_ANNOTATIONS below); the auto-migration
     should NOT emit a token_collateral_circulating row for the MakerDAO
     USDC PSM address — the analyst-curated row supersedes.

Usage:
    cd nextgen_dbt/
    python dbt_scripts/export_protocol_contracts_token_relationships_seed.py [--dry-run]

    --dry-run: append LIMIT 10 to the SELECT, print the SELECT + the 10 rows to
               stdout, do not write CSV. Cheap preview against prod.
    --output: explicit output path (default: models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv)

This script is prod-read-only by design — Phase 2 reads existing
`parent_contract_address` rows from `GOLD.PROTOCOLS_METADATA.protocol_contracts`
and emits a CSV. There is no `--target` flag; the query is hardcoded to PROD.
The output CSV is committed to the repo + loaded into dev/prod separately by
dbt seed (which respects its own --target flag).

Output CSV columns (matches the §2.A.ii schema):
    chain,
    contract_address,
    linked_chain,
    linked_token_address,
    relationship_type,
    source_identifier,
    active_from,
    active_to,
    notes

After running:
    1. Review the diff: `git diff protocol_contracts_token_relationships_seed.csv`
    2. Optionally merge with STARTER_ROWS_ANNOTATIONS (multi-bridge + collateral) —
       this script emits ONLY the migrated_from_parent_column rows; the
       analyst-curated starter rows live in a separate seed file or are appended
       by hand at Phase 2 PR time.
    3. dbt seed --select protocol_contracts_token_relationships_seed --full-refresh

Cross-reference:
    Design doc: nextgen_dbt/documentation/metrics/protocol_contracts_unified_design.md
    §7.2 Phase 2 + §11 immediate-populate records.
    Plan doc: ~/farm-artemis-data/lumbergh/planning/2026-05-19-phase2-prescope-bolton.md
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
OUTPUT_DEFAULT = (
    REPO_ROOT
    / "nextgen_dbt"
    / "models"
    / "dimensions"
    / "protocol_contracts"
    / "seeds"
    / "protocol_contracts_token_relationships_seed.csv"
)

SOURCE_QUERY = """
-- Phase 2 migration SELECT — reads `gold_protocol_contracts` and emits one row
-- per non-NULL parent_contract_address linkage, mapped to the iteration #4
-- relationship_type vocabulary. ORDER BY natural-key for byte-stable output.
--
-- Filter: only current SCD2 rows with non-NULL parent_contract_address AND
-- contract_type in the Fork C5 umbrella set. Other parent linkages are
-- incidental metadata; design doc §3.A.SKIP audit.
WITH source_rows AS (
    SELECT
        LOWER(pc.chain)                                          AS chain,
        LOWER(pc.contract_address)                               AS contract_address,
        LOWER(pc.chain)                                          AS linked_chain,
        LOWER(pc.parent_contract_address)                        AS linked_token_address,
        CASE pc.contract_type
            WHEN 'treasury'                THEN 'token_issuer_held'
            WHEN 'premint'                 THEN 'token_issuer_held'
            WHEN 'pegkeeper'               THEN 'token_issuer_held'
            WHEN 'peg_stability_mechanism' THEN 'token_issuer_held'
            WHEN 'bridge'                  THEN 'token_bridge_lock'
        END                                                      AS relationship_type,
        'migrated_from_parent_column'                            AS source_identifier,
        DATE '1970-01-01'                                        AS active_from,
        NULL::DATE                                               AS active_to,
        -- notes: emit ONLY the durable description from the source dim.
        -- No migration-phase prefix, no legacy contract_type echo — that
        -- info lives on source_identifier and on the upstream gold row.
        -- Notes should describe what the address-token relationship IS,
        -- not the process by which the row landed here.
        COALESCE(pc.description, '')                             AS notes
    FROM GOLD.PROTOCOLS_METADATA.protocol_contracts pc
    WHERE pc.parent_contract_address IS NOT NULL
      AND pc.contract_type IN (
          'treasury',
          'premint',
          'pegkeeper',
          'peg_stability_mechanism',
          'bridge'
      )
      AND pc.is_current = TRUE
)
SELECT
    chain,
    contract_address,
    linked_chain,
    linked_token_address,
    relationship_type,
    source_identifier,
    active_from,
    active_to,
    notes
FROM source_rows
ORDER BY chain, contract_address, linked_chain, linked_token_address, relationship_type, active_from;
"""

CSV_HEADER = [
    "chain",
    "contract_address",
    "linked_chain",
    "linked_token_address",
    "relationship_type",
    "source_identifier",
    "active_from",
    "active_to",
    "notes",
]


def run_snow_query(sql: str) -> list[dict]:
    """Execute SQL via `snow sql` and return parsed rows.

    Uses the standard `snow sql -c artemis` connection (per repo convention).
    Output format is JSON for parser-stable reading; the script converts to
    CSV on write.

    Prod-read-only: the source query (SOURCE_QUERY) hardcodes
    `GOLD.PROTOCOLS_METADATA.protocol_contracts`. No target switching here —
    the script's job is to capture a one-time snapshot of the prod dim's
    parent_contract_address linkages for migration. The output CSV is
    target-agnostic; dbt seed handles dev/prod loading independently.
    """
    cmd = [
        "snow",
        "sql",
        "-c",
        "artemis",
        "-q",
        sql,
        "--format",
        "json",
    ]
    result = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if result.returncode != 0:
        sys.stderr.write(f"snow sql failed (exit {result.returncode}):\n")
        sys.stderr.write(result.stderr)
        sys.exit(result.returncode)
    # snow sql emits JSON array of objects; parse + return.
    # Snowflake returns column names UPPERCASE in JSON output — lowercase at the
    # parse boundary so downstream code (write_csv, CSV_HEADER) stays consistent.
    try:
        parsed = json.loads(result.stdout)
    except json.JSONDecodeError as e:
        sys.stderr.write(f"snow sql output is not JSON: {e}\n")
        sys.stderr.write(result.stdout[:2000])
        sys.exit(2)
    return [{k.lower(): v for k, v in row.items()} for row in parsed]


def write_csv(rows: list[dict], output_path: Path) -> None:
    """Write rows to CSV with the canonical header order."""
    output_path.parent.mkdir(parents=True, exist_ok=True)
    with output_path.open("w", newline="") as f:
        writer = csv.DictWriter(
            f,
            fieldnames=CSV_HEADER,
            lineterminator="\n",  # repo-wide CSV convention
            quoting=csv.QUOTE_MINIMAL,
        )
        writer.writeheader()
        for row in rows:
            normalized = {
                col: (
                    ""
                    if row.get(col) is None
                    else str(row[col])
                )
                for col in CSV_HEADER
            }
            writer.writerow(normalized)


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__.split("\n\n")[0],
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help=(
            "Append LIMIT 10 to the query, print the SELECT + the 10 rows to "
            "stdout, do not write CSV. Cheap prod-read preview."
        ),
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=OUTPUT_DEFAULT,
        help=f"Output CSV path. Default: {OUTPUT_DEFAULT.relative_to(REPO_ROOT)}",
    )
    args = parser.parse_args()

    if args.dry_run:
        # Append LIMIT 10 to cap the scan; dry-run is meant to be cheap.
        query = SOURCE_QUERY.rstrip().rstrip(";") + "\nLIMIT 10;\n"
        print("-- Generated SELECT (Phase 2 export, dry-run mode with LIMIT 10):")
        print(query)
        print("-- Running LIMIT-10 query:")
    else:
        query = SOURCE_QUERY

    rows = run_snow_query(query)
    print(f"# fetched {len(rows)} rows from gold_protocol_contracts.")

    if args.dry_run:
        for i, row in enumerate(rows, 1):
            print(f"  [{i}] {row}")
        return 0

    # Zero-row guard: a header-only CSV would silently REPLACE the existing seed
    # under `dbt seed --full-refresh`, dropping the Phase 1 starter rows + any
    # analyst-curated additions. Refuse to write and exit non-zero so the
    # operator can investigate (PROD connection lost? source filter wrong?
    # parent_contract_address backfill rolled back?).
    if not rows:
        sys.stderr.write(
            "ERROR: zero rows returned from gold_protocol_contracts. "
            "Refusing to write an empty CSV — this would wipe the existing seed "
            "under `dbt seed --full-refresh`. Investigate the source query / "
            "PROD connection before re-running.\n"
        )
        return 1

    write_csv(rows, args.output)
    # Display the path relative to REPO_ROOT when possible (canonical default).
    # Fall back to the as-given path when the operator passed a relative or
    # outside-repo path — cosmetic only, the file is already written.
    try:
        display_path = args.output.resolve().relative_to(REPO_ROOT)
    except ValueError:
        display_path = args.output
    print(f"# wrote {len(rows)} rows → {display_path}")
    print()
    print("Next steps:")
    print(f"  1. git diff {display_path}")
    print("  2. Optionally append the analyst-curated starter rows")
    print("     (multi-bridge + MakerDAO USDC PSM token_collateral_circulating).")
    print("  3. dbt seed --select protocol_contracts_token_relationships_seed --full-refresh")
    return 0


if __name__ == "__main__":
    sys.exit(main())
