# QH vocabulary — full-word `<source-A>_vs_<source-B>` pattern

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED)
**PR(s):** #4830
**Related:** [API-down column rename incident](2026-05-19-api-down-column-rename-incident.md)

## Decision

Align QH comparison-cube column vocabulary to the full-word `<source-A>_vs_<source-B>`
pattern, where source names come from a closed set: `{legacy, scrubbed, raw, external}`.

**Five identifier renames:**

| Old identifier | New identifier | Axis |
|---|---|---|
| `nextgen_all_value` | `nextgen_raw_value` | Value column (paired with `nextgen_scrubbed_value` and `legacy_value`) |
| `status_lg_scrubbed` | `status_legacy_vs_scrubbed` | Primary A↔B axis (re-renames what #4827 landed) |
| `status_lg_nx` | `status_legacy_vs_raw` | Diagnostic A↔C axis (legacy vs raw nextgen) |
| `status_parity_nx` | `status_scrubbed_vs_raw` | Diagnostic B↔C axis (scrubbed vs raw nextgen) |
| `status_nx_ext` | `status_raw_vs_external` | Diagnostic external sanity axis |

200 line-substitutions across 16 files; pure column-name + identifier substitution with
no formula or semantic change. The diff is symmetric (200 insertions / 200 deletions).

## Rationale

**Why the full-word `vs` pattern:**

- **Readability.** `status_lg_nx` reads as opaque shorthand; `status_legacy_vs_raw`
  reads as natural language and self-documents the axis. The QH frontend, analyst
  ad-hoc queries, and Notion / external doc references all read clearer with the
  full-word form.
- **Closed source vocabulary.** `{legacy, scrubbed, raw, external}` is the full set of
  comparison sources today. The pattern `<source>_vs_<source>` generates the
  canonical column name for any pair without arbitration; no risk of two engineers
  spelling the same axis differently.
- **No collision with the value-column suffixes.** Value columns use
  `<source>_value` (singular per source); status columns use the relational
  `<source-A>_vs_<source-B>` form. Reader can infer the column shape from the suffix
  pattern.
- **Convergence to canonical naming.** The `_legacy_vs_scrubbed` shape was already
  the canonical form in the flavors docs. The QH cube SQL had drifted to abbreviated
  forms during the iterative rollout. This PR brings the SQL into alignment with the
  ratified docs.

**Why re-rename `status_lg_scrubbed` (the fix from #4827) so quickly:**

#4827 was a fast cut to unblock the QH frontend production failure (see
[API-down column rename incident](2026-05-19-api-down-column-rename-incident.md)).
That PR shipped `status_lg_scrubbed` as the canonical rename target because (a) it
matched the names already in the flavors docs at the time, and (b) the unblock could
not wait for a broader vocabulary alignment.

Ratify of the full-word `vs` pattern shortly after means the canonical form moves to
`status_legacy_vs_scrubbed`. The intermediate `status_lg_scrubbed` was a stepping-stone
that lived ~hours; this PR makes the final form match the docs' canonical shape.

## Alternatives considered

- **Keep `_lg_scrubbed` short form indefinitely.** Rejected — `_lg` is opaque; the
  full-word form self-documents. Short-form abbreviations recur across the cube SQL
  (status, abs_diff, rel_diff) and accumulate cognitive cost over time.
- **Use `<source-A>_to_<source-B>` instead of `_vs_`.** Rejected — `_to_` reads as
  directional (source A → source B), implying a flow or transformation. `_vs_` is
  symmetric, matching the underlying `abs(value_a - value_b)` semantic which is
  direction-agnostic.
- **Use `<source-A>_<source-B>` (no separator word).** Rejected — `status_legacy_scrubbed`
  is ambiguous; could parse as "scrubbed-version of the legacy status." The `_vs_`
  separator removes the ambiguity.
- **Compress the source names** (`leg_vs_scr`, etc.). Rejected — defeats the
  readability gain. The slightly longer column names are paid once at the schema layer
  and read many times by downstream consumers.

## Implementation

**Files changed — 16 total:**

**SQL models (10):**

- `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_date.sql`
- `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_contract_date.sql`
- `nextgen_dbt/models/quality_hub/comparison/agg_comparison_homepage.sql`
- `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_dau.sql`
- `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_supply.sql`
- `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql`
- `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_count.sql`
- `nextgen_dbt/models/quality_hub/comparison/vw_comparison_stablecoin_transfer_volume_all.sql`
- `nextgen_dbt/models/quality_hub/migration_validation/vw_migration_validation_a_c_agreement.sql`

**Schema (1):** `nextgen_dbt/models/quality_hub/comparison/_comparison.yml`

**Docs (6):**

- `nextgen_dbt/models/quality_hub/migration_validation/CLAUDE.md`
- `nextgen_dbt/documentation/metrics/flavors/migration_from_legacy.md`
- `nextgen_dbt/documentation/metrics/flavors/filtered.md`
- `nextgen_dbt/documentation/metrics/flavors/decisions_log.md`
- `nextgen_dbt/documentation/metrics/flavors/README.md`
- `nextgen_dbt/documentation/metrics/rollout_playbook.md`

**Validation:**

- `dbt parse` (nextgen_dbt) — exit 0. Pre-existing warnings unrelated to this PR.
- `dbt compile -s` over all 9 affected SQL models — exit 0, no errors.
- Verified zero references to any of the 5 old identifier patterns remain in
  `nextgen_dbt/`.
- Verified 200 references to the new identifier patterns across the 16 expected files.

**Post-merge:** cubes re-materialized via the Path A regen pattern (~14 min on 2XL).
Frontend re-deploy required to query `STATUS_LEGACY_VS_SCRUBBED` after the dbt PR
merges and re-mat completes. Coordination handled out-of-band — merge order is
dbt-PR → re-mat → frontend re-deploy.

## Notes / Caveats

- **Source-column string literal `'nextgen_all'`** is emitted in the long-form
  `vw_comparison_stablecoin_*` views (e.g., `'nextgen_all'::varchar as source`) and
  consumed by the cube's pivot (`max(case when source = 'nextgen_all' then value end)
  as nextgen_raw_value`). The pivot continues to work because column names and
  source-string values are decoupled, but a consistency rename to `'nextgen_raw'`
  aligns the source vocabulary too. Trivial follow-up.
- **Paired diff columns** `abs_diff_lg_parity` / `rel_diff_lg_parity` — left over from
  the parity-era naming. Not in scope here; a future sweep can bring them under the
  same `_legacy_vs_scrubbed` discipline.
- **Production metrics-cube columns** (`_all` / `_scrubbed` suffixes on cubes under
  `nextgen_dbt/models/metrics/`) — handled in a separate branch coordinated with
  frontend consumers; not in scope for this QH-only vocabulary alignment.
- **Pattern governance.** Adding a new comparison source in the future (e.g.,
  `external_chainlink`, `partner_dune`) means adding to the `{legacy, scrubbed, raw,
  external}` source set and generating `<source-A>_vs_<source-B>` columns for the new
  pairings. No naming arbitration required — the pattern is determined by the source
  set + the relational form.
