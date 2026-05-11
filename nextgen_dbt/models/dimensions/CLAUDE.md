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

The chains dim has an additional active-list cross-check via `test_chain_assignment_returns_single_row` against `evm_chains_config()` — which independently closes the intentionality axis (consumer-side: "if the chain is registered, it must surface as current"). That cross-check is the natural-absence-dim equivalent of the retire-flag intentionality signal.

---

## DDL-first ordering — adopting the pattern on an existing dim

For a dim that needs `is_active` + `deprecated_date` columns ADDED (the typical path for B-1 adoption), **never add columns to a dbt seed before the underlying Snowflake table has the column.** A seed re-materialization against a table missing the column fails with column-not-found, blocking the dim's pipeline until manually resolved.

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

## Adoption status across existing dims

The retire-flag pattern is in mid-adoption across the fleet:

| Dim | Pattern adoption | Notes |
|-----|------------------|-------|
| `chains` | Carve-out (delete-by-absence) | Forking-event retirement; `test_chain_assignment_returns_single_row` provides intentionality cross-check via `evm_chains_config()`. |
| `protocol_contracts` | Columns present (`is_active`, `deprecated_date`); silver wiring pending. | B-1 adoption is dbt-only — DDL already exists on Snowflake. |
| `protocols` | Columns pending DDL + seed; silver wiring pending. | B-2 adoption pending Chris ratify on DDL plan. |
| `coingecko_token_contracts` | Columns pending DDL + seed; silver wiring pending. | B-3 adoption pending Chris ratify on DDL plan. The `coingecko_canonical_overrides_seed` already implements the intentionality signal at the view layer (NULL = exclusion); the dim-level retire-flag is the SCD2-layer equivalent. |
| `address_labels` | Columns pending DDL + seed; silver wiring pending. | B-4 adoption pending Chris ratify on DDL plan. Currently `+enabled: false`; cheap to wire while the pathway is dormant. |
| `events_metadata` | Carve-out (delete-by-absence — events accumulate; no retire semantic). | No seed surface; topics are observed and never retire. |

The Fix A + Fix C + Fix D axes (deterministic windowing + preventive seed unique test + detective N>1-history-resolves-to-1-current test) were closed by PR #4411 across the SCD2 dims. The Fix B sweep (this convention's adoption) is sequenced separately because each pathway needs the DDL-first ordering above.

Legacy `silver_chain_contract_addresses_map` is a non-SCD2 dedup helper with a separate tied-priority accumulation bug — out of scope for this convention; in-flight fix tracks separately.

---

## Cross-references

- `bolton_scd2_seed_audit.md` — the 4-fix framing (Fix A/B/C/D) this convention codifies.
- `bolton_silver_first_principles_audit.md` — the silver-layer rationale for why `silver_coingecko_token_contracts`'s multi-cg-id preservation is intentional, vs `silver_chain_contract_addresses_map`'s accumulation bug.
- Per-dim `CLAUDE.md` files under each dim directory — operational guidance for the specific dim (full-refresh protection, warehouse choices, dim-specific quirks).
