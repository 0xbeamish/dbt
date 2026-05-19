# Dimensions — CLAUDE.md

Convention guidance for SCD Type 2 dimension models under `nextgen_dbt/models/dimensions/`. Read alongside the parent `nextgen_dbt/CLAUDE.md` and the per-dim CLAUDE.md files (e.g. `coingecko/token_contracts/CLAUDE.md`, `coingecko/token_prices/CLAUDE.md`).

This file is the canonical reference for the SCD2 retire-flag pattern — what shape every dim should follow, where the carve-outs live, and the DDL-first ordering when adopting the pattern on an existing dim.

---

## Principle stack — every SCD2 dim must satisfy

Four layers, applied in order:

**(1) ≤1 `is_current=TRUE` per natural-key partition — STRICT.** More than one current row for the same partition is a bug. Enforced via `unique_combination_of_columns(name=unique_current_<dim>, where=is_current=true)` on each gold dim.

**(2) 0 `is_current=TRUE` rows ALLOWED — PERMISSIVE.** A partition with zero current rows is valid only when the absence is intentional (the natural-key has been retired / deprecated / never existed at this version of the dim). The dim's invariant is "at most one current row," not "exactly one."

**(3) Retire signal must be CARRIED.** A partition that resolves to 0 current rows must do so via an explicit signal a future engineer (or downstream consumer) can recognize as "intentional retire" rather than "silent SCD2 break." Without this signal, the two states look identical from the gold surface: rows simply missing.

**(4) Deterministic SCD2 windowing for N>1 inputs.** The within-partition `lead/lag` and gold `qualify row_number()` must be deterministic for any input row count. Tied-key non-determinism (the mantle bug) is closed by adding `attribute_hash` (or equivalent) as the tertiary tiebreaker in both the silver `lead/lag` and the gold `qualify`. See `bolton_scd2_seed_audit.md` for the full Fix-A pattern.

Layers (1) + (4) together close the "too many current rows" axis. Layer (3) closes the "missing intentionality" axis. Without (3), a buggy SCD2 emits the same surface shape as a legitimate retire — and the bug is invisible to consumers.

---

## Canonical retire-flag pattern

Every SCD2 dim seed should carry two retire-signal columns:

| Column | Type | Default | Purpose |
|--------|------|---------|---------|
| `is_active` | `boolean` | `TRUE` | Hard kill signal. Operator flips to `FALSE` when a natural-key should immediately no longer surface as current. |
| `deprecated_date` | `date` | `NULL` | Scheduled-retire signal. Operator sets the date the natural-key should stop being current. NULL = no scheduled retirement. |

Silver SCD2 windowing gates `is_current=TRUE` on:

```sql
is_active = TRUE
  AND (deprecated_date IS NULL OR deprecated_date > current_date)
```

The predicate is applied in the SCD2 windowing CTE — the row that would otherwise win on `next_change_ts IS NULL` is gated by the retire predicate; if the predicate fails, that partition's current row count drops to zero (intentional retire) rather than promoting an arbitrary winner.

### Why both columns

- **`is_active = FALSE`** is the immediate-effect signal. Use when a natural-key needs to drop from current rows right now (e.g., a contract was reissued and the prior version is wrong; a protocol is being de-listed today).
- **`deprecated_date IS NOT NULL`** is the forward-effect signal. Use when the natural-key needs to retire on a specific future date (e.g., a token's wrapped variant is migrating to a new address on a known cutover date; a protocol's grant program has a known end date).
- **Both NULL/TRUE = active row.** Standard case. Gold's current slice surfaces the partition's latest SCD2 row.

The predicate's `OR (deprecated_date > current_date)` clause means scheduled-retire rows surface as current UNTIL the scheduled date passes, then drop. The SCD2 history retains the row (with `is_current=FALSE`); the retire event is preserved for audit.

### Effects rationale

This pattern (ratified per Chris msgs 2671, 2675, 2677):

- **Preserves audit trail of retire events.** A retired row stays in gold as historical SCD2 versions; consumers can reconstruct "this contract was canonical on date X" by querying point-in-time, not just current.
- **Supports scheduled retires.** Operators can pre-stage deprecations without timing the seed edit to the cutover date.
- **Lets consumers write generic queries.** "Find the truly-current row for partition X" is a uniform query shape across every dim that follows this convention — `WHERE is_current = TRUE` returns the right answer everywhere.
- **Closes the intentionality axis.** When a partition has zero current rows, the retire-flag row carries the *why* — gold's audit trail names the operator, the date, and (via the row's `attribute_hash`-tracked history) the prior state.

---

## Carve-out — natural-absence dims

A dim qualifies for the *delete-by-absence* convention (no `is_active` / `deprecated_date` columns) when **all** of these hold:

1. **Retire is structurally rare.** Natural-keys in this dim almost never retire in normal operations.
2. **No scheduling need.** Retires are forking events, not planned deprecations — the operator never needs to pre-stage a future-dated retire.
3. **Absence fits the semantic.** A natural-key disappearing from the seed is unambiguous; downstream consumers don't need a labeled retire signal to interpret the absence.

When a dim qualifies, **document the deviation INLINE in the SCD2 model file** with explicit reasoning:

```sql
{#
    DELETE-BY-ABSENCE — this dim does NOT follow the canonical retire-flag
    pattern (no is_active / deprecated_date columns). Rationale:
    <reason rooted in the three carve-out criteria>.
#}
```

The inline note lets future engineers see the deviation without grepping; reviewers can validate the carve-out against the criteria on the spot.

### Candidate carve-out: `chains`

Chain retirement is a forking event (a chain dies entirely) rather than a planned deprecation. Adding `is_active` / `deprecated_date` columns would be dead schema — fields with no realistic operational use. The dim retires chains by absence.

The chains dim has an additional active-list cross-check via `test_chain_assignment_returns_single_row` against all VM family config macros (`evm_chains_config()`, `svm_chains_config()`, `nearvm_chains_config()`, `tvm_chains_config()`, `movevm_chains_config()`, `cosmos_chains_config()`, `xrpl_chains_config()`) — which independently closes the intentionality axis (consumer-side: "if the (chain, vm_type) pair is registered, it must surface as current"). That cross-check is the natural-absence-dim equivalent of the retire-flag intentionality signal.

### Candidate carve-out: `coingecko_token_contracts`

Carve-out reasoning per the three criteria:

1. **Bronze-driven, not seed-driven.** The dim's SCD2 input is `bronze_chain_contract_addresses_coingecko` (CG-API observations) + `bronze_chain_contract_addresses_seed` (a supplementary manual seed that ADDS rows, not a primary retire surface). There is no editable seed CSV per natural-key to gate via `is_active` / `deprecated_date`.
2. **Delete-by-absence already works naturally.** When CG-API stops emitting a `(coingecko_token_id, chain, contract_address)` row, silver `change_detection`'s lead/lag boundary closes the prior `is_current=TRUE` row by absence. No explicit retire flag needed for the bronze-side delisting case.
3. **Explicit exclusion handled elsewhere.** The `coingecko_canonical_overrides_seed` already implements the explicit-exclusion semantic at the view layer via `canonical_coingecko_token_id IS NULL` (Tempo `pathUSD` is the canonical example — CG has no correct cg_id, so the pair is excluded from `vw_coingecko_token_contracts_canonical` entirely). That seed + the canonical view's anti-join close the intentionality axis for cases where the dim-level row exists but should not surface to consumers.

Additional rationale specific to this dim:

- **Intentional multi-cg-id history preservation.** The dim's SCD2 partition is `(coingecko_token_id, chain, contract_address)` — 3-col — precisely because CG legitimately keeps multiple cg_ids pointing at the same on-chain contract (rebrands, bridge variants, OFT-style address-sharing, CG-side metadata bugs). Each cg_id occupies its own SCD2 partition and is retained as an audit trail. Adding canonical retire-flag columns to this dim would muddy that intent — "retire" would have to choose between "retire this cg_id" (per-partition) and "retire this contract" (cross-cg_id), and the dim's natural-key shape resists the latter framing.

The dim has **two retire paths** that together satisfy the intentionality axis without retire-flag columns:

- **Bronze-side absence** (CG stops emitting a cg_id row → silver lead/lag closes its `is_current`). Use when CG itself drops a token.
- **Canonical-view exclusion** (operator adds a row with `canonical_coingecko_token_id IS NULL` to `coingecko_canonical_overrides_seed`). Use when CG keeps emitting but the on-chain contract should not surface canonically.

**Net:** no `is_active` / `deprecated_date` columns to add at the dim level; canonical-pattern adoption for this dim is the carve-out path, not the retire-flag path. See `coingecko/token_contracts/silver/silver_coingecko_token_contracts.sql` header docstring + `coingecko_canonical_overrides_seed.csv` schema docs for the per-dim narrative.

---

## DDL-first ordering — adopting the pattern on an existing dim

For a dim that needs `is_active` + `deprecated_date` columns ADDED (the typical path for B-1 adoption), **never add columns to a dbt seed before the underlying Snowflake table has the column.** A seed re-materialization against a table missing the column fails with column-not-found, blocking the dim's pipeline until manually resolved.

**Scope:** for SEED-managed tables, dbt seed materialization is already CREATE OR REPLACE TABLE on every run — the natural seed full-refresh on PR merge handles schema additions atomically. The DDL-first ordering below applies to NON-seed tables (Snowflake-only or pipeline-managed) where there is no equivalent atomic refresh path.

### Required ordering

1. **DDL on Snowflake first.** Add the columns to the seed's target table with safe defaults:
   - `is_active boolean DEFAULT TRUE`
   - `deprecated_date date DEFAULT NULL` (nullable)
2. **Seed CSV second.** Add the new columns to the seed CSV with values per row. The first run after DDL will MERGE / re-materialize cleanly because the underlying table already has the schema.
3. **dbt seed re-materializes.** No column-not-found error; existing rows populate the new columns from CSV values.
4. **Silver SCD2 model PR.** Wire the retire predicate into the silver SCD2 windowing CTE. Now consumers gating on `is_current=TRUE` see retire-aware behavior.

### Anti-pattern to refuse

A PR that adds `is_active` / `deprecated_date` columns to a seed CSV without a prior DDL change is a regression — every run between the seed edit and someone noticing the column-not-found failure leaves the pipeline broken. Always pair the seed-CSV change with confirmation that the DDL has landed; preferably split into two PRs (DDL first, seed + silver second) for explicit sequencing.

---

## Delete-by-absence — also valid for cleanup

Even on dims that follow the canonical retire-flag pattern, **deleting a row from the seed** naturally closes the SCD2 record. Mechanism: the silver `change_detection` lead/lag boundary closes the prior `is_current=TRUE` row when no replacement row arrives for that natural-key; the partition's current count drops to zero.

Use cases:

- **Cleanup of accidental adds.** Operator added a row in error and wants it gone with no audit-trail footprint.
- **Provisional rows.** A natural-key was added to test a flow, then removed when the test concluded.

Two paths coexist:

- **Light path (delete-by-absence).** Drop the row from the seed. SCD2 history preserves the prior versions; the partition's current count drops to zero by absence. No retire-event row in gold.
- **Heavy path (retire-flag).** Set `is_active=FALSE` (or `deprecated_date`) on the row. SCD2 history retains the row with the retire signal carried; the retire event itself is auditable in gold.

Heavy path is appropriate when the retire is a real operational event the dim's consumers should be able to reconstruct (e.g., a contract is officially de-listed; a protocol is being sunset). Light path is appropriate when there's nothing to audit (the row should never have existed).

---

## Surrogate-key derivation hazard for in-place FK fixes

Class of trap: when a dim's surrogate key embeds a derived FK from another dim, an in-place `UPDATE` that fixes the FK column without recomputing the surrogate column leaves the row stranded. The next time the materialization re-derives the surrogate from the (now-canonical) FK, the rebuild produces a new-prefix row that doesn't match the stranded one — and `MERGE` `INSERT`s alongside instead of overwriting. Result: silent duplication per natural key, surfacing only when downstream uniqueness asserts catch it.

### The shape

The trap lives wherever a dim's surrogate key follows the pattern `concat(derived_fk, ':', nk)` (or any composition that mixes a re-derived FK with a stable NK). The FK is re-derived at materialization time from a join to its parent dim's current state; the surrogate column drifts whenever the parent dim's FK value changes for the same NK.

The lone known case in the fleet is `protocol_contracts`, whose bronze derives:

```sql
concat(
    cl.artemis_chain_id,
    ':',
    lower(pc.contract_address)
) as artemis_protocol_contract_id,
```

where `cl.artemis_chain_id` comes from `inner join gold_chains_metadata where is_current = true`. The chain hash is the moving part; the contract address is stable. An operator UPDATE that fixes `chain` + `vm_type` + `artemis_chain_id` for an orphan row but does *not* recompute `artemis_protocol_contract_id` leaves the surrogate using the deprecated chain hash. The next bronze rebuild produces canonical-prefix rows alongside; silver picks them up above its watermark; gold MERGEs on the silver-derived `change_id` and INSERTs alongside the operator-touched row.

### Every materialized layer is at risk

The trap propagates: bronze re-derives, silver passes through but inherits, gold MERGEs on a key derived from the silver surrogate. Operator-touched UPDATE values survive at each layer until *that* layer's MERGE finds a conflicting key — at which point both rows coexist.

- **Bronze** — active trap site. The join to the parent dim recomputes the surrogate prefix every run.
- **Silver** — propagates the trap. Passes the surrogate through from `existing_rows` (`{{ this }}`) or `new_rows_with_hash` (bronze); operator UPDATEs survive but get joined by new-prefix rows on the next watermark advance.
- **Gold** — latent poison. A prior partial UPDATE that fixed the FK column without recomputing the surrogate creates rows that look fine *today* (single `is_current = TRUE` per NK; silver+bronze had matching stale-surrogate rows propagating through) but activate the moment the upstream layers rebuild from canonical state. The gold MERGE on `change_id` finds no match for the new-prefix row → INSERTs alongside → uniqueness asserts fire.

### Operational rule

**When fixing FK orphans in any layer that materializes the embedded surrogate, prefer `DELETE` over `UPDATE`-in-place. If `DELETE` is too invasive for some reason, `UPDATE` is only safe if you *also* recompute every surrogate column that embeds the FK.**

The clean shape is the chains-Layer-1 pattern (and the protocol_contracts repeat from the 2026-05-15 incident):

1. Identify the affected NKs.
2. DELETE the orphan rows from **every** layer that materializes the embedded surrogate — including gold. Don't leave gold rows behind on the assumption "gold MERGE will overwrite them" — it won't, because the surrogate-derived MERGE key drifts.
3. Let the next pipeline run repopulate canonical-surrogate rows from the canonical seed via canonical parent-dim state.

Defensive WHEREs on each DELETE: use the deprecated NK columns (e.g., `where chain = 'near' and vm_type = 'near'`) so the scope is auditable per chain. Per-chain row counts let you verify the DELETE landed exactly what you expected before committing.

### Empirical evidence — 2026-05-15 incident

PR #4634 had earlier UPDATEd 7 gold `protocol_contracts` rows to set canonical `artemis_chain_id` for the NEAR + TON NKs after the chains_metadata stale-seed incident. It left `vm_type` + `artemis_protocol_contract_id` stale. The rows looked clean at the time (silver+bronze had matching stale-surrogate rows propagating through; no test fired). The poison was latent.

The trap activated during cleanup of #4645 (Joanna's audit of 35 silver+bronze orphan FK rows). The dispatched UPDATE-in-place plan was caught at the Step 1 SCD2 mechanism check; pivoted to DELETE → rebuild for silver+bronze (28 + 7 rows). Chris (tg 4023) then surfaced the gold concern; the diagnostic confirmed all 7 gold rows had stale `artemis_protocol_contract_id` AND stale `vm_type` despite canonical `artemis_chain_id`. DELETEd 7 gold rows. Layer-complete cleanup: 42 rows total (28 + 7 + 7). See #4652 for the full incident write-up.

### Auditing other dims

Diagnostic query shape for any candidate dim:

```sql
select count(*),
       sum(case
           when artemis_<dim>_id = concat(<derived_fk>, ':', lower(<natural_key>))
           then 0 else 1
       end) as n_mismatch
from gold.<schema>.<dim>
where is_current = true;
```

`n_mismatch > 0` means at least one row has latent poison from a prior partial UPDATE.

The 2026-05-15 audit run (under #4652) found `protocol_contracts` is the only dim across the audited surface that embeds a derived FK in its surrogate. Every other audited dim — `coingecko_token_contracts`, `coingecko_token_prices`, `events_metadata`, `protocols`, `chains` — uses NK-anchored content-hash surrogates or has no FK to embed. `address_labels` is deferred until it's re-enabled. The trap is **structurally contained** to the one outlier; the rest of the fleet already follows the safe pattern.

### Discipline going forward

- **New dim authors:** prefer `dbt_utils.generate_surrogate_key([nk_col_1, nk_col_2, …])` over `concat(derived_fk, ':', nk)`. The content-hash form is invariant under FK migrations on parent dims.
- **New dim authors:** gold layer as a view eliminates the latent-poison vector entirely. Use a view unless there's a clear performance reason to materialize.
- **Operators fixing FK orphans:** default to DELETE → rebuild; only UPDATE-in-place if all embedded-surrogate columns are recomputed atomically.
- **Reviewers:** when a dim PR introduces a new surrogate key that concatenates a derived FK, push back and require either the content-hash alternative or a written justification that names the trap and explains how it's mitigated.

---

## Adoption status across existing dims

The retire-flag pattern is in mid-adoption across the fleet:

| Dim | Pattern adoption | Notes |
|-----|------------------|-------|
| `chains` | Carve-out (delete-by-absence) | Forking-event retirement; `test_chain_assignment_returns_single_row` provides intentionality cross-check via all VM family config macros (EVM, SVM, NEARVM, TVM, MoveVM, Cosmos, XRPL). |
| `protocol_contracts` | **ADOPTED** (PR #4423). Silver `is_current` gated on retire predicate; hybrid detective test (PR #4421) treats retired NKs correctly. | B-1 shipped 2026-05-11. |
| `protocols` | **ADOPTED** (this PR). Seed CSV gains `is_active` + `deprecated_date` columns (no DDL bridge — dbt seed full-refresh handles the schema change atomically per Chris ratify msg 2757). Silver `is_current` gated on the canonical predicate. Detective test evolved to hybrid pattern. | B-2 shipped via this PR. 0 silent-survivor retirees pre-adoption (Step 1 diagnostic) — pure future-proofing. |
| `coingecko_token_contracts` | Carve-out (bronze-driven + canonical-view exclusion). | Bronze-driven SCD2 — no editable seed to gate; delete-by-absence already closes silver `is_current` when CG drops a row. Explicit exclusion lives at the view layer via `coingecko_canonical_overrides_seed` NULL-canonical semantic (Tempo `pathUSD`). Multi-cg-id history is intentionally preserved per partition for audit. See the carve-out section above. |
| `address_labels` | Columns pending DDL + seed; silver wiring pending. | B-4 adoption pending Chris ratify on DDL plan. Currently `+enabled: false`; cheap to wire while the pathway is dormant. |
| `events_metadata` | Carve-out (delete-by-absence — events accumulate; no retire semantic). | No seed surface; topics are observed and never retire. |

The Fix A + Fix C + Fix D axes (deterministic windowing + preventive seed unique test + detective N>1-history-resolves-to-1-current test) were closed by PR #4411 across the SCD2 dims. The Fix B sweep (this convention's adoption) is sequenced separately because each pathway needs the DDL-first ordering above.

Legacy `silver_chain_contract_addresses_map` is a non-SCD2 dedup helper with a separate tied-priority accumulation bug — out of scope for this convention; in-flight fix tracks separately.

---

## Detective test evolution (hybrid pattern, retire-aware)

The Fix D detective tests shipped via PR #4411 assert "exactly 1 current row per NK" unconditionally. That shape was correct PRE-retire-flag-adoption — every NK in every dim was expected to surface a current row, and 0-current was unambiguously a bug.

Once a dim adopts the canonical retire-flag pattern (Fix B-N), a legitimate 0-current state becomes possible (`is_active=FALSE` or `deprecated_date <= current_date`). An unmodified exactly-1 detective test would fire `severity=error` on intentional retires — re-introducing daily Dagster failure noise the moment the dim's first retired row lands.

### The hybrid pattern (canonical shape going forward)

A retire-aware detective test asserts BOTH principle-stack axes:

```sql
-- Branch 1 — Axis 1 (STRICT, ALWAYS):
--   count(is_current=TRUE) <= 1 per NK.
--   Fail on > 1. Catches Fix A regression (silver windowing produces
--   2+ current rows from tied (change_ts)).
--
-- Branch 2 — Axis 2 (PERMISSIVE when retire signal carried):
--   count(is_current=TRUE) = 1 required ONLY for non-retired NKs.
--   Retired NKs (is_active=FALSE OR deprecated_date <= current_date in
--   the seed) are ALLOWED 0 current rows.
--   Fail on count_current = 0 AND not is_retired. Catches silent-absence
--   without firing on intentional retires.
```

Shape (template):

```sql
with histories as (
    select <nk_cols>,
           count(*) as history_count,
           sum(case when is_current then 1 else 0 end) as current_count
    from {{ ref('gold_<dim>') }}
    group by <nk_cols>
),
seed_retire_status as (
    select <nk_cols_normalized>,
           (coalesce(is_active, TRUE) = FALSE
               OR (deprecated_date IS NOT NULL AND deprecated_date <= current_date)
           ) as is_retired
    from {{ ref('<dim>_seed') }}
),
joined as (
    select h.*, coalesce(s.is_retired, FALSE) as is_retired
    from histories h
    left join seed_retire_status s on <join_keys>
)
select <nk_cols>, history_count, current_count, is_retired, <failure_reason>
from joined
where current_count > 1
   or (current_count = 0 and not is_retired)
```

Non-seed-driven NKs (e.g., bronze-discovered contracts) fall through the LEFT JOIN with `is_retired = NULL → coalesce FALSE` → treated as non-retired → exactly-1 still required. Correct semantic: no retire signal exists for those NKs, so silent absence remains a bug shape.

### Forward + backward compatibility

The hybrid pattern is **backwards-compatible**: pre-Fix-B-N silver wiring, retired NKs still surface as `is_current=TRUE` (silver doesn't yet gate on the retire predicate), so branch 2 never fires; test PASSes as it did under the exactly-1 shape.

The hybrid pattern is **forward-aware**: post-Fix-B-N silver wiring, retired NKs drop to `count_current=0` and the test's `is_retired` filter excludes them from branch 2 → no daily failure noise on legitimate retires.

### Per-dim adoption status

| Dim | Detective test shape | Adoption trigger |
|-----|---------------------|------------------|
| `chains` | (bespoke `test_chain_assignment_returns_single_row` cross-checks all VM family config registries) | Carve-out — no retire-flag pattern; intentionality lives in the active-list cross-check. |
| `protocol_contracts` | **HYBRID** | Adopted ahead of Fix B-1 silver wiring (this PR) — seed already has `is_active` + `deprecated_date`; test ships first so Fix B-1 doesn't re-introduce failure noise on first retire. |
| `protocols` | **HYBRID** | Adopted in Fix B-2 PR (this PR) — seed CSV gains `is_active` + `deprecated_date`; silver retire predicate + detective test evolution ship together in one PR. |
| `coingecko_token_contracts` | exactly-1 (legacy shape — stays) | Carve-out from the retire-flag pattern (see canonical-pattern doc above). Bronze-driven SCD2 + canonical-view exclusion together cover the intentionality axis without retire-flag columns; the exactly-1 detective test is the right shape because intentional absence is handled upstream (bronze-side CG drop closes `is_current` automatically; canonical-view exclusion drops at view layer, not dim layer — gold rows still exist for excluded contracts). |
| `address_labels` | exactly-1 (legacy shape, lockstep-disabled with the `+enabled: false` dim) | Will evolve as part of Fix B-4 PR (re-enable + adopt retire-flag together). |

### Dispatch coupling — codified

**When a Fix B-N PR adds retire columns to a seed via DDL, the SAME PR must evolve its detective test to the hybrid shape.** No exceptions: shipping the silver retire predicate without evolving the test creates a daily failure surface on first retire; shipping the test without the silver predicate is harmless (backwards-compatible) but pointless. Bundle both in the Fix B-N PR.

The `protocol_contracts` case (PR #4421) was a leading exception — the DDL was already in place; the test evolution shipped ahead of the silver wiring (PR #4423) so Fix B-1 could land cleanly. **For B-2 (this PR), the seed-CSV schema change + silver wiring + test evolution ship together in one PR** — per Chris ratify msg 2757, dbt seed's full-refresh materialization handles the schema change atomically (no DDL bridge needed because the seed is not pipeline-managed). Same single-PR bundling expected for B-4 when it ships.

---

## Cross-references

- `bolton_scd2_seed_audit.md` — the 4-fix framing (Fix A/B/C/D) this convention codifies.
- `bolton_silver_first_principles_audit.md` — the silver-layer rationale for why `silver_coingecko_token_contracts`'s multi-cg-id preservation is intentional, vs `silver_chain_contract_addresses_map`'s accumulation bug.
- Per-dim `CLAUDE.md` files under each dim directory — operational guidance for the specific dim (full-refresh protection, warehouse choices, dim-specific quirks).
- #4652 — the surrogate-key-derivation-hazard incident write-up + full audit run (2026-05-15). Source for the "Surrogate-key derivation hazard for in-place FK fixes" section above.
