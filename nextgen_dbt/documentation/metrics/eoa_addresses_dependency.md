# `eoa_addresses` Join Dependency Assessment

Canonical source-of-truth for which `eoa_addresses` joins in `nextgen_dbt/` are load-bearing after `_p2p` retirement.

## Verdict — PARTIAL DROP

| Status | Count | Joins |
|---|---:|---|
| **DROP** | 2 | `agg_daily_evm_token_supply` + `agg_daily_evm_token_supply_chain` cube bodies |
| **KEEP** | 4 | The 4 `vw_evm_*_labeled` views (balances + token_transfers + native_transfers + transactions) |
| **TOTAL** | 6 | — |

The DROP set is removed in PR #4736 (this PR). The KEEP set is the 4 labeled views — they produce flags consumed by `labeled_transfer_type` (`classify_labeled_transfer_type` macro), which feeds 100+ downstream files across `_observed` + `_filtered` semantics.

## Per-view + per-column matrix

| Producer view | EOA-derived column(s) | Direct downstream readers | Classification | Verdict |
|---|---|---|---|---|
| `vw_evm_address_balances_labeled` | `is_wallet` | Pre-PR-#4736: `agg_daily_evm_token_supply.{p2p_supply_usd, p2p_supply_native, p2p_holder_count}`; `agg_daily_evm_token_supply_chain.{p2p_supply_usd, p2p_holder_count}`; `metrics_parity_index.yml::p2p_stablecoin_tokenholder_count` query | `_p2p` flavor (sunset) | **DROP join from supply cubes**; the balances-labeled view's `is_wallet` column is retained for ad-hoc query-time use — only the 2 cube-internal joins go |
| `vw_evm_token_transfers_labeled` | `is_from_wallet`, `is_to_wallet`, `labeled_transfer_type` | `labeled_transfer_type` → ~100 files (breakdowns, transfer-volume cubes both `_observed` + `_filtered`, address-grain cubes, by-entity cubes, parity siblings, p2p view, `metric_catalog_seed.csv`). `is_from_wallet` / `is_to_wallet` NOT directly read by any downstream cube — consumed only inside the `classify_labeled_transfer_type` macro | (d) Cross-flavor labeling — both `_raw` and `_scrubbed` need the transfer-type discriminator | **KEEP** |
| `vw_evm_native_transfers_labeled` | `is_from_wallet`, `is_to_wallet`, `labeled_transfer_type` | Same shape as token_transfers_labeled — `labeled_transfer_type` drives downstream consumers including native-transfer breakdowns and native-flavor cubes | (d) Cross-flavor labeling | **KEEP** |
| `vw_evm_transactions_labeled` | `is_from_wallet`, `is_to_wallet` | Transaction-categorization fall-back (`category = 'EOA'` for empty calldata + nonzero value) and transactions-grain metrics. Both `_raw` and `_scrubbed` transaction surfaces need this. | (d) Cross-flavor labeling | **KEEP** |

## Classification key

Each EOA-derived column falls into exactly one of these buckets:

- **(a) `_p2p`-specific** — wallet-filtered supply / volume / holder columns whose definition starts with `WHEN is_wallet THEN ... ELSE 0`. The supply cubes' `p2p_supply_*` columns and the `p2p_holder_count` columns fall here. `_p2p` flavor is retired in nextgen; columns in this bucket are dropped.
- **(b) `_artemis` / Fork F** — wallet-aware MEV exclusion + Ethena `contract_to_contract` removal. Used by the legacy `_artemis` flavor; not adopted by any current nextgen cube. Empty in the current matrix.
- **(c) `_filtered` (legacy `_all` filter recreation)** — applies to **transfer-volume** cubes only, via the single-cube architecture where `_filtered` is a column emitted alongside `_observed` using `SUM(CASE WHEN <legacy filter set> THEN amount END)`. The `_filtered` filter set is `(NULL/zero filter) + (self-transfer exclusion) + (intra-CEX tx-level same-app filter)` — **none of these reference `is_wallet`**, so no `_labeled`-view EOA join is required for `_filtered` to work. Empty in the current matrix.
- **(d) Cross-flavor labeling** — needed equally by every flavor (`_raw`, `_scrubbed`, future). The 4 `_labeled` views' EOA joins all fall here: they produce `labeled_transfer_type`, which is the transfer-type discriminator used in every transfer-volume breakdown regardless of flavor. Joins in this bucket stay.
- **(e) Scrubbed-only dependency** — a `is_wallet`-derived column that survives `_p2p` retirement because `_scrubbed` (or some other surviving flavor) needs it. Empty. No such usage exists post `_p2p` sunset.

## Why supply cubes' EOA joins drop and labeled views' joins stay

Two design facts:

1. **`_filtered` is a transfer-volume concept, not a supply concept.** The single-cube architecture ships paired `_observed` + `_filtered` columns on **transfer-volume** cubes (`agg_daily_evm_token_transfer_metrics` and siblings). Supply cubes are point-in-time stock measures, not flow measures — they do not have a `_observed` / `_filtered` distinction. The supply cubes' historical `p2p_supply_*` columns were `_p2p`-flavor (filter on `is_wallet`), not `_scrubbed`-flavor.

2. **`_scrubbed`'s filter set does not reference `is_wallet`.** `_scrubbed` filters are NULL/zero on `amount_usd`/`amount_native`, self-transfer exclusion (`from_address != to_address`), and intra-CEX tx-level same-app exclusion. None of these need EOA detection. The transfer-type discriminator `labeled_transfer_type` (which DOES need `is_wallet`) lives on the `_labeled` views and is consumed downstream — but the EOA join providing that discriminator is on the VIEW side, not the cube side. The cube can compute `_scrubbed` via column projection on the labeled view; it never needs to JOIN `eoa_addresses` directly.

Conclusion: supply cubes lose the EOA join (PR #4736); labeled views retain it (no migration; load-bearing for `labeled_transfer_type`).

## Migration steps

1. **LANDED (PR #4736):** `eoa_addresses` LEFT JOIN + `is_wallet` derivation + 3 (production) / 2 (chain-grain) `p2p_supply_*` / `p2p_holder_count` columns dropped from `agg_daily_evm_token_supply` and `agg_daily_evm_token_supply_chain`. `-- depends_on: eoa_addresses` line removed. `p2p_stablecoin_supply` parity entry retired in `nextgen_dbt/contracts/metrics_parity_index.yml`. **Note:** `p2p_stablecoin_tokenholder_count` parity entry is STILL PRESENT in `metrics_parity_index.yml` (lines 402–425); slated for removal alongside the rest of the Option C cleanup.
2. **No further migration.** The 4 labeled views' joins remain load-bearing. `labeled_transfer_type` is the single connection point and is consumed broadly.
3. **No `dim_address_labels` or `eoa_addresses` source-side change.** Both dims stay in production unchanged.

## Cross-VM consistency

Out of scope for this assessment — nextgen Phase 2 is EVM-only and the EOA-join discussion is EVM-specific. Per-VM EOA-style dims (`dim_solana_eoa_addresses`, `dim_near_eoa_addresses`, etc.) live in the legacy `models/` tree and are not consumed by nextgen metrics today.

## Bottom line

`_p2p` retirement is consistent with the labeled-view KEEP verdict: the two coexist. Supply cubes shed the join because their only consumer of `is_wallet` was `_p2p`-flavor columns; labeled views keep the join because `labeled_transfer_type` is needed by every transfer-volume cube regardless of flavor.
