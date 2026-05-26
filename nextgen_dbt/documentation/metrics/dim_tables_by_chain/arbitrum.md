# Dim tables — arbitrum

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for arbitrum.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage + asymmetry status — both filled. Crosswalk coverage closure (2026-05-26) via `/expand-stablecoin-universe arbitrum` — universe fully covered against legacy authority (0 new rows); 1 hygiene correction staged — see § SBC protocol_code hygiene correction (2026-05-26) below.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_ARBITRUM_STABLECOIN_BRIDGE_ADDRESSES` | 1 | [`../../../../models/staging/arbitrum/fact_arbitrum_stablecoin_bridge_addresses.sql`](../../../../models/staging/arbitrum/fact_arbitrum_stablecoin_bridge_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0xaf88d065e77c8cc2239327c5edb3a432268e5831` | USDC | Circle | 1 | `0x2df1c51e09aecf9cacb7bc98cb1742757f163df7` | bridge |

## Notes

Arbitrum is the only chain using `mantle`-family classification rule (canonical `from=0x0` only — no premint dim) but DOES have a bridge dim with 1 USDC bridge address. Per `agg_chain_stablecoin_transfers.sql` Arbitrum is in the `mantle/sonic/hyperevm/arbitrum/linea/plasma/monad/tempo` group which only uses canonical `from/to = 0x0` for mint/burn classification — the bridge dim is the only dim-table surface for Arbitrum.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_ARBITRUM_STABLECOIN_BRIDGE_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna)..

## Macro coverage status (Lens 1) — ⚠ ASYMMETRY (biggest impact)

- Labels macro: **NO** — arbitrum is not in either elif at [`stablecoin_metrics_automatic_labels.sql:12-39`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql). Default pass-through. Bridge balance is NOT zeroed in `agg_daily_stablecoin_breakdown_with_labels_silver`.
- Transfers macro: **NO** — arbitrum is in the no-dim `mantle/sonic/hyperevm/arbitrum/linea/plasma/monad/tempo` branch at [`agg_chain_stablecoin_transfers.sql:329-355`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql). `is_mint = from_address in ('0x0...')` only — bridge dim NOT consumed.
- Bridge-supply silver: **YES** — arbitrum IS in `bridge_chains` at [`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql:9`](../../../../models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql). The bridge-supply silver DOES decompose this address as bridged-out (native=$6.42B; bridged=-$2.32B; net_circ=$4.09B).

**Empirical live impact:** ~$3.75B fake circulating supply + ~$6.52B/month inflated transfer volume on arbitrum USDC. **Largest single asymmetry by dollar impact.** See [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) §5 + bug filing [#4567](https://github.com/Artemis-xyz/dbt/issues/4567).

## SBC protocol_code hygiene correction (2026-05-26)

`/expand-stablecoin-universe arbitrum` run on 2026-05-26.

**Legacy-authority coverage (Phase 2):** fully covered, 0 new rows.
- Universe anchor `FACT_ARBITRUM_STABLECOIN_CONTRACTS` (26 rows) maps 1:1 to the 26 nextgen stablecoin `token` rows in `protocol_contracts_seed.csv`.
- Bridge authority `FACT_ARBITRUM_STABLECOIN_BRIDGE_ADDRESSES` (1 row: USDC `0xaf88d065…5831` ↔ `0x2df1c51e…3df7`) already present as both a `bridge`/`circle` dim row and a `token_bridge_lock` crosswalk row.
- No legacy `_PREMINT_ADDRESSES` table (arbitrum is bridge-only).

**Emitted-data coverage (Phase 1.6):** clean — 0 contracts with live emitted data (1-yr lookback across `_BALANCES`, `_METRICS_ALL/_ARTEMIS/_P2P`, `_TRANSFERS`, `_P2P_STABLECOIN_TRANSFERS`, and `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS`) missing from either authority. 0 legacy DAG anomalies.

**Hygiene correction (Phase 1.5, Rule H1.1 — HIGH confidence):**

| `(chain, contract_address)` | column | before → after | inference path |
|---|---|---|---|
| `(arbitrum, 0xfdcc3dd6671eab0709a4c0f3f53de9a333d80798)` — SBC | `protocol_code` | `unknown` → `sbc` | same-address-cross-chain match: the identical address is `protocol_code='sbc'` on **polygon** and **base**; `sbc` is a valid protocol (`protocols_seed.csv` — Brale "Stable Coin", fiat_backed_stablecoin). |

Attribute-only edit on a non-surrogate column — `(chain, vm_type, contract_address)` untouched, so bronze re-derives the same `artemis_protocol_contract_id` and silver emits a clean new SCD2 version (prior `unknown` row demoted to `is_current=FALSE`, audit trail preserved).

**Cross-chain pattern (informational):** SBC `0xf9fb20b8e097904f0ab7d12e9dbee88f2dcd0f16` is `protocol_code='unknown'` on **avalanche**, and that exact address is `sbc` on optimism + ethereum — a parallel gap. Suggest running `/expand-stablecoin-universe avalanche` to close it.

**Inline macro literals (Phase 3):** 0 actionable findings. Every hardcoded non-sentinel literal in the stablecoin macros is branch-gated to a chain arbitrum never enters (FDUSD pair → `ethereum`/`tron` branch; FIDD/USAT → `ethereum` branch); remaining `0x0000…0000` / `system` / tron / ton literals are mint/burn sentinels, not custody.

### Phase 2.E — chain-list-membership audit (informational)

Branches where `arbitrum` is absent. Most fall through to generic EVM paths (functional); the mint/redemption-by-symbol model is the one true non-fall-through gap.

| File:line | Branch | Effect for arbitrum |
|---|---|---|
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12` | `{% if chain in ('ethereum','tron') %}` | absent → generic path (already documented as the labels asymmetry above) |
| `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:31` | `{% elif chain in ('solana','celo','ton','sui','polygon','avalanche','aptos','kaia','katana','near') %}` | absent → generic `else` |
| `macros/stablecoins/stablecoin_balances.sql:28` | `{% elif chain in ('celo','base','sonic',…,'provenance') %}` | absent → generic `else` balances path |
| `macros/p2p/p2p_stablecoin_transfers.sql:9` | `{% if chain in ('solana','near','ton','ripple','hyperevm','provenance') %}` | absent → generic EVM path |
| `models/metrics/stablecoins/breakdowns/fact_stablecoin_mint_redemption_activity_symbol.sql:9` | `chain_list = ['ethereum','base','tron','solana','polygon','bsc','mantle','katana','avalanche']` | **absent, no fall-through → arbitrum mint/redemption-by-symbol genuinely unprocessed.** Analyst decision: extend `chain_list` or confirm intentional. |

### Discovery report — novel RWA authority patterns (promotion candidates)

Phase 0b surfaced an RWA authority surface for arbitrum not in `references/canonical-legacy-patterns.md`. Promotion candidates:
- `models/staging/rwa/addresses/fact_<chain>_rwa_addresses.sql` — second universe-anchor surface (arbitrum: BUIDL/TBILL/USDY/FOBXX), joined by `macros/rwa/rwa_balances.sql`.
- `models/staging/rwa/balances/fact_<chain>_rwa_balances.sql` + `models/staging/rwa/fact_<chain>_rwa_supply_by_date_and_chain.sql` — RWA emitted-data analogs.
- `macros/wallets/get_wallet_stablecoin_data.sql` → `dim_<chain>_wallets_stablecoin_metrics.sql` — authority macro behind the §6 row-105 wallet-metrics file.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
