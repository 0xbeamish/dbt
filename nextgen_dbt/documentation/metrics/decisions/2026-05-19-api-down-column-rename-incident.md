# API-down incident — `status_lg_parity` → `status_lg_scrubbed` rename

**Ratified:** 2026-05-19
**Status:** Implemented (MERGED)
**PR(s):** #4827
**Related:** [QH vocabulary full-word `vs` pattern](2026-05-19-qh-vocabulary-full-word-vs-pattern.md)

## Decision

The QH frontend was querying the canonical `STATUS_LG_SCRUBBED` column but the deployed
view exposed the old name `status_lg_parity`, producing `invalid identifier
STATUS_LG_SCRUBBED` errors that blocked the analyst flow.

**Root cause:** the rename `status_lg_parity` → `status_lg_scrubbed` was specified in
the flavors design docs in multiple places (`flavors/migration_from_legacy.md` L14, L66,
L74, L104; `flavors/scrubbed.md` L116; `flavors/README.md` L33). PR #4785 (wide-cube
`_all`/`_scrubbed` cutover) ratified the underlying VALUE-column rename
(`nextgen_parity_value` → `nextgen_scrubbed_value`). The paired STATUS column rename
never landed. The rename lived only in markdown.

**Fix:** rename `status_lg_parity` → `status_lg_scrubbed` across 5 files (3 QH
comparison SQL models + comparison schema YAML + migration-validation guidance file),
15 occurrences total, pure column-name substitution with no formula or behavior change.

## Rationale

**Why `_parity` is the column that renames (not `_nx`):**

Both `status_lg_parity` and `status_lg_nx` exist in the QH cubes; they are NOT synonyms.

- `status_lg_parity` is computed from `abs(nextgen_scrubbed_value - legacy_value)`. The
  formula already matches the "scrubbed" semantic — only the name is stale. **This is
  the column that renames.**
- `status_lg_nx` is computed from `abs(nextgen_all_value - legacy_value)`. The
  orthogonal A↔C (legacy vs raw nextgen) diagnostic axis. **Stays unchanged at this PR.**

A naive `_nx → _scrubbed` rename would produce a column called `status_lg_scrubbed`
carrying the legacy-vs-`nextgen_all` diff — silent semantic bug worse than the
invalid-identifier error. Cross-checked against the flavors docs which explicitly
state `status_lg_scrubbed, formerly status_lg_parity`.

**Why this is a separate landing from the broader vocabulary rename:**

The API-down blocker was time-sensitive (frontend production failure). The rename `_parity → _scrubbed`
is a fast cut that resolves the visible incident in a single PR. The broader
full-word `_lg_scrubbed → _legacy_vs_scrubbed` vocabulary alignment landed in a
follow-up PR (#4830) — see [QH vocabulary full-word `vs` pattern](2026-05-19-qh-vocabulary-full-word-vs-pattern.md).

## Alternatives considered

- **Rename `_nx → _scrubbed` instead.** Rejected — would produce a silent semantic bug
  where `status_lg_scrubbed` carries the legacy-vs-`nextgen_all` diff, not the
  legacy-vs-`nextgen_scrubbed` diff. Empirically wrong; cross-checked against the
  flavors docs.
- **Land the full vocabulary rename (`_parity → _legacy_vs_scrubbed` directly) in one
  PR.** Rejected — the API-down blocker needed a fast cut; landing the full vocabulary
  in one PR would have extended review time and prolonged the production failure
  window. Two-PR landing (incident fix + vocabulary alignment) ships the unblock
  immediately and the alignment shortly after.
- **Add an aliased column carrying the new name alongside the old.** Rejected — adds
  permanent two-column-same-data drift; the right answer is the single canonical name.
  The dual-name window was implicit during the days when the docs and the deployed
  view diverged; closing that window decisively is preferable to formalizing it.

## Implementation

**Changes — 5 files, 15 occurrences:**

| File | Occurrences |
|---|---|
| `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_date.sql` | 8 |
| `nextgen_dbt/models/quality_hub/comparison/agg_comparison_chain_contract_date.sql` | 3 |
| `nextgen_dbt/models/quality_hub/comparison/agg_comparison_homepage.sql` | 1 |
| `nextgen_dbt/models/quality_hub/comparison/_comparison.yml` | 2 (column block + `accepted_values` test on both `agg_comparison_chain_contract_date` and `agg_comparison_chain_date`) |
| `nextgen_dbt/models/quality_hub/migration_validation/CLAUDE.md` | 1 (descriptive sentence) |

`vw_migration_validation_a_c_agreement.sql` was checked but does not reference
`status_lg_parity` (reads only `rel_diff_lg_nx` + `status_lg_nx`) — left untouched.

**Validation:**

- `dbt parse` (nextgen_dbt) — clean. Pre-existing warnings unrelated to this PR.
- `dbt compile -s agg_comparison_chain_contract_date agg_comparison_chain_date
  agg_comparison_homepage vw_migration_validation_a_c_agreement` — exit 0, no errors.
- Verified zero `status_lg_parity` references remain in `nextgen_dbt/models/`
  post-rename.
- Verified 33 `status_lg_nx` references untouched (orthogonal axis preserved).

**Post-merge:** cubes re-materialized via the Path A regen pattern (~14 min on 2XL) so
the deployed view exposes `status_lg_scrubbed`. The data-platform fleet fired the
re-mat post-merge per the standard sequencing — see
[Path A regen sequencing](2026-05-19-path-a-regen-sequencing.md).

## Notes / Caveats

- **Lessons captured for future doc-only ratifications:**
  - **Docs-vs-deployed-view drift is silent until consumer hits the gap.** The rename
    lived in markdown for days before the frontend caught it. Future ratifications
    that name a column rename should land the SQL change in the same PR-window or
    immediately after, not as a "follow-up sweep."
  - **Frontend coordination must surface BEFORE the deploy.** The QH frontend
    re-pointed to `STATUS_LG_SCRUBBED` based on the doc rename; the deployed view
    never matched. A pre-deploy column-existence handshake would have caught this
    instead of taking down the analyst flow.
  - **The paired-rename trap.** Value columns (`nextgen_parity_value` →
    `nextgen_scrubbed_value`) and their paired status columns (`status_lg_parity` →
    `status_lg_scrubbed`) must rename together. PR #4785 ratified the value rename
    but did not include the status rename. Future paired renames should be enumerated
    explicitly in the PR body's "files changed" inventory to catch the omission at
    review.
- **Out of scope for this PR (deferred to follow-up):**
  - **Paired diff columns** `abs_diff_lg_parity` / `rel_diff_lg_parity` — not renamed
    here. Per ratified scope, the frontend's `invalid identifier` error only hit the
    status column; consistency-rename of the abs/rel siblings landed in #4830's
    broader vocabulary alignment.
  - **Drop `status_lg_parity` from any parity-cube safety surface** — scheduled after
    ~30-day soak with `status_lg_scrubbed` healthy.
  - **`status_parity_nx` and similar `_parity`-suffixed identifiers** — reference the
    parity-vs-nx diagnostic axis, not the column the flavors design renames; not
    in scope.
