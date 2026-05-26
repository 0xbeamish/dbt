---
title: NULL `amount_raw` extraction contract + downstream filter requirements
description: Why `fact_evm_token_transfers.amount_raw` is intentionally NULL on extraction overflow, when downstream consumers do and don't need to filter, and the SQL-precedence gotcha that bit production on 2026-05-24.
audience: Engineering team owning core/evm or address-balance-derived metrics.
last_updated: 2026-05-25
---

# NULL `amount_raw` extraction contract

## §1 — Why `amount_raw` can be NULL upstream

`fact_evm_token_transfers.amount_raw` is `NUMBER(38,0)` (the Snowflake hard cap). The extraction macro (`macros/sql_operations/build_token_transfer_extraction.sql`) calls `TRY_TO_NUMBER` on the on-chain log data. For pathological / adversarial contracts whose transfer amounts exceed `~10^38`, `TRY_TO_NUMBER` returns NULL instead of raising.

This NULL is **intentional observability**: the extraction config (`macros/config/token_transfer_extraction_config.sql`) deliberately preserves these rows so the `test_token_transfers_extraction_coverage` test can monitor the NULL rate. A `COALESCE`-to-0 would silently invent zero-value transfers that didn't happen — worse than NULL because it pollutes downstream arithmetic without surfacing.

The NULLs are **intrinsic NUMBER(38,0) overflow**, not a UDF bug. Empirical validation (2026-05-23 partition): 100% of NULL `amount_raw` rows have underlying `decoded_log:"value"` ≥ 10^38. Zero rows would be recoverable by any UDF or downstream serialization change — the values genuinely exceed Snowflake's NUMBER cap. The scientific-notation representation occasionally visible in `decoded_log:"value"` (e.g. `1.743e+74`) is Snowflake's VARIANT rendering of integers > 10^38, not a precision-loss artifact.

Empirical scale (last 30-90 days):
- ~30-80K NULL rows / 30 days fleet-wide across `fact_evm_token_transfers`.
- Dominated by a small number of adversarial contracts. Persistent example: ethereum `0x40fd72257597aa14c7231a7b1aaa29fce868f677` — 28,784 / 29,779 transfers NULL (96.6%) over Feb 24 – May 24, 2026.
- Spiky example: polygon `0x624859c7f6f9ab89725b25db36d42379eae3fa7b` — drove the 2026-05-13 polygon spike (7,747 NULLs in one day); went quiet 2026-05-14.

See [#3851 (updated 2026-05-25)](https://github.com/Artemis-xyz/dbt/issues/3851#issuecomment-4536723363) for the per-contract breakdown and [#3855](https://github.com/Artemis-xyz/dbt/issues/3855) for the overflow-handling policy epic.

### When downstream consumers must filter — narrower than first stated

The original framing was "**downstream consumers that perform arithmetic on `amount_raw` MUST filter `WHERE amount_raw IS NOT NULL` themselves.**" That's stronger than necessary. Snowflake's aggregate functions ignore NULL inputs in mixed groups and only return NULL when **every** input row is NULL — see [Snowflake `SUM` docs](https://docs.snowflake.com/en/sql-reference/functions/sum) and [aggregate functions overview](https://docs.snowflake.com/en/sql-reference/functions-aggregation). For most consumers this means NULL `amount_raw` rows are silently dropped from sums without distorting the result.

The filter is **required** when:

1. The model has, or is likely to grow, a `not_null` test on an aggregate column derived from `amount_raw` (e.g. `balance_raw`, `daily_net_flow_raw`). A SUM-over-all-NULL window returning NULL is a test failure waiting to happen — this is exactly how the 2026-05-24 incident below originated.
2. The model's grain produces **all-NULL groups frequently**. The canonical case is `fact_evm_address_balances`, where the grain is per `(artemis_chain_id, address, contract_address, block_date)`: a single overflow contract's transfers on a single day land in one window and produce NULL aggregate rows.
3. The model computes ratios where `transfer_count` (which includes NULL-amount rows) appears in the denominator and a SUM of `amount_*` appears in the numerator. Without the filter, numerator and denominator have different scopes and the ratio is slightly biased.

The filter is **not required** when:

1. Aggregates are at coarse grain (chain/day, chain/protocol/day, symbol/day, etc.) where all-NULL groups are rare. NULL aggregate rows that do occur surface adversarial-contract activity as observability — typically a feature, not a bug.
2. The model has no `not_null` test on aggregate columns derived from `amount_raw`. Snowflake's NULL semantics keep the math correct without an explicit filter.

The fleet-wide `nextgen_dbt/models/metrics/evm/cubes/agg_*_evm_transfer_metrics_*` cubes fall in the "not required" category today — they aggregate at coarser grain than `fact_evm_address_balances` and they don't carry `not_null` tests on aggregate columns. Audit + decision recorded in [#5145](https://github.com/Artemis-xyz/dbt/issues/5145) (closed as not-planned).

## §2 — Why the test on `fact_evm_token_transfers.amount_raw` is `warn`, not `fail`

`#5029` (merged 2026-05-22) downgraded `not_null_fact_evm_token_transfers_amount_raw` to `warn` severity. The rationale: extraction overflow is upstream-uncontrolled (chain data, not pipeline bug). Failing the test would block every Dagster run on a permanent upstream condition. The warn lets the test continue surfacing the NULL rate as observability without blocking job completion.

`#5029` also added the downstream-consumer filter at `fact_evm_address_balances.sql` line 163:

```sql
where {{ cte_filter_sql }}
    and amount_raw is not null
```

The intent was: NULL amount_raw rows would no longer propagate into address-balance aggregations.

The same `warn`-not-`fail` rule applies to any test on a column that is legitimately NULL by design. **Adding `not_null` tests at `error` severity on aggregate columns derived from `amount_raw` is the failure pattern that produced the 2026-05-24 incident** (`balance_raw`, `daily_net_flow_raw` were added at error severity in PR #4751 and converted a tolerable steady-state NULL pattern into a hard test failure). If a new aggregate column is added downstream, default its `not_null` test to `warn` until the contract's filter implications are confirmed.

## §3 — The 2026-05-24 incident: filter precedence bug

**Symptom**: 6500+ rows/day on `fact_evm_address_balances` with `balance_raw IS NULL` AND `daily_net_flow_raw IS NULL`. Two `not_null` tests (added recently with 30-day `where` filter) failed the Dagster `open_source_snowflake_nextgen_dbt_assets` asset, taking the daily `daily_nextgen_evm_core_job` red. Pattern persisted across 2 image builds (pre- and post-#5029 merge).

**Root cause**: SQL operator precedence. `build_ab_cte_filter` emitted an unwrapped OR-clause group:

```sql
(block_date >= dateadd(day, -3, sysdate()::date))
OR chain IN (SELECT backfill_value FROM _ab_backfill_targets WHERE backfill_type = 'chain')
OR contract_address IN (SELECT ...)
OR from_address IN (SELECT ...)
OR to_address IN (SELECT ...)
```

The cube's `WHERE {{ cte_filter_sql }} AND amount_raw IS NOT NULL` therefore compiled to:

```sql
WHERE
    (date_filter)
    OR chain IN (...)
    OR contract_address IN (...)
    OR from_address IN (...)
    OR to_address IN (...)
        AND amount_raw IS NOT NULL
```

Per SQL operator precedence (`AND` > `OR`), this parses as:

```sql
WHERE A OR B OR C OR D OR (E AND amount_raw IS NOT NULL)
```

The filter applied **only to the last OR branch** (`to_address IN backfill`). The primary date-lookback branch (which fires on every steady-state incremental) admitted NULL `amount_raw` rows. For tuples where ALL transfers for `(chain, contract, address, block_date)` had NULL `amount_raw` — i.e. an extraction-overflow contract — the SUM aggregation produced NULL `daily_net_flow_raw`, which propagated through the cumulative-balance window into NULL `balance_raw`.

## §4 — The unambiguous signature pattern

A row affected by this bug has a fingerprint that's not producible by any other code path in `fact_evm_address_balances`:

| Column | Value | Why |
|---|---|---|
| `transfer_count` | > 0 | rows DID exist — `SUM(xfer_count=1)` is non-NULL |
| `daily_credits_raw` | exactly `0.0` | `SUM(CASE WHEN flow_raw > 0 THEN flow_raw ELSE 0)` — NULL > 0 is unknown → ELSE branch → 0 |
| `daily_debits_raw` | exactly `0.0` | same as credits |
| `daily_net_flow_raw` | NULL | `SUM(flow_raw)` returns NULL when all inputs are NULL (Snowflake SUM semantic) |
| `balance_raw` | NULL | cumulative `SUM(daily_net_flow_raw)` over window — NULL propagates |

If you see this combination in production data, the upstream contract emits NULL `amount_raw` AND the consumer-side filter is not effective.

## §5 — The fix: macro composition contract

**Rule**: any macro emitting a boolean expression for a `WHERE` clause MUST wrap its emit in outer parens, so callers can safely compose `AND` clauses without precedence surprise.

Convention is set by the 3 peer macros in `macros/incremental/`:

- `build_ab_pred_filter` returns `"(" ~ base_pred ~ ")"`
- `build_chain_date_pred_filter` returns wrapped output via `return("(" ~ ...)`
- `build_chain_date_range_pred_filter` same

`build_ab_cte_filter` was the **outlier** — wrapped only on one of 4 input combos. The 2026-05-24 fix wraps unconditionally on the incremental-mode branch, aligning with the convention. Non-incremental branch (`lookback_days is none`) is unchanged.

Caller-side `WHERE {{ macro }} AND extra_filter` shapes now compose correctly: the `AND extra_filter` binds to the entire OR-group, not just the last branch.

## §6 — Verification

After the fix, the compiled WHERE clause for `fact_evm_address_balances` becomes:

```sql
WHERE
    (
        (date_filter)
        OR chain IN (...)
        OR contract_address IN (...)
        OR from_address IN (...)
        OR to_address IN (...)
    )
    AND amount_raw IS NOT NULL
```

The filter now binds globally. New NULL aggregate rows stop accumulating from the next incremental forward.

Existing NULL rows (pre-fix) were cleared on 2026-05-24 via one-shot DDL (9896 rows deleted across 17 chains; bsc 6690, ethereum 1448, base 837, polygon 389, hyperevm 157, arbitrum 51, mantle 41, ink 21, monad 19, linea 16, celo 16, plasma 12, sonic 11, worldchain 6, tron 6, katana 4, sei 3). Post-DELETE `not_null` test result = 0.

Unit test: `macros/tests/test_build_ab_cte_filter.sql` (10 cases — scenario matrix + precedence-safety simulation + sibling-macro consistency).

## §7 — Cross-references

- `models/core/evm/fact_evm_address_balances.sql:153-163` — call-site filter, with comment block explaining the extraction contract.
- `models/core/evm/CLAUDE.md` "Parse-Time vs Execute-Time" — related Jinja-rendering-gotcha class (different mechanism but same "looks-right-but-isn't" failure mode).
- `macros/incremental/build_ab_cte_filter.sql` — the macro itself, with inline comment block above the outer-parens wrap explaining the precedence rule.
- `macros/sql_operations/build_token_transfer_extraction.sql` — where NULL `amount_raw` originates.
- `macros/config/token_transfer_extraction_config.sql` — the contract documenting NULL `amount_raw` as intentional observability.
- PR #5029 — added the consumer-side filter at the call site. Filter was correct in INTENT but neutered by macro emit shape.
- PR for this fix — wraps macro emit so the #5029 filter applies globally.

## §8 — Sibling-VM scope

The `build_ab_cte_filter` macro is also consumed by:

- `fact_movevm_address_balances.sql` (enabled): NO caller-side AND clause. Pre-fix behavior was already correct (no precedence bug to trigger). Post-fix output adds an outer-paren pair that is logical identity — zero behavior change. Verified: `GOLD.MOVEVM.ADDRESS_BALANCES` has 0 NULL `balance_raw` rows in production.
- `fact_tvm_address_balances.sql` (disabled): does not materialize today. Future-enable path benefits from the convention being in place.

The fix is EVM-active, MOVEVM-no-op, TVM-future-safe. No cross-VM regression risk.
