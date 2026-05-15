# Dim tables — arbitrum

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for arbitrum.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage + asymmetry status — both filled.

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

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1) — ⚠ ASYMMETRY (biggest impact)

- Labels macro: **NO** — arbitrum is not in either elif at [`stablecoin_metrics_automatic_labels.sql:12-39`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql). Default pass-through. Bridge balance is NOT zeroed in `agg_daily_stablecoin_breakdown_with_labels_silver`.
- Transfers macro: **NO** — arbitrum is in the no-dim `mantle/sonic/hyperevm/arbitrum/linea/plasma/monad/tempo` branch at [`agg_chain_stablecoin_transfers.sql:329-355`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql). `is_mint = from_address in ('0x0...')` only — bridge dim NOT consumed.
- Bridge-supply silver: **YES** — arbitrum IS in `bridge_chains` at [`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql:9`](../../../../models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql). The bridge-supply silver DOES decompose this address as bridged-out (native=$6.42B; bridged=-$2.32B; net_circ=$4.09B).

**Empirical live impact:** ~$3.75B fake circulating supply + ~$6.52B/month inflated transfer volume on arbitrum USDC. **Largest single asymmetry by dollar impact.** See [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) §5 + bug filing [#4567](https://github.com/Artemis-xyz/dbt/issues/4567).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
