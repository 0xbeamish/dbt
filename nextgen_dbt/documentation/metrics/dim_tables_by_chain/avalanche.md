# Dim tables — avalanche

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for avalanche.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage + asymmetry status — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_AVALANCHE_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/avalanche/fact_avalanche_stablecoin_premint_addresses.sql`](../../../../models/staging/avalanche/fact_avalanche_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0x9702230a8ea53601f5cd2dc00fdbc13d4df4a8c7` | USDT | Tether | 1 | `0x5754284f345afc66a98fbb0a0afe71e0f007b949` | premint |

## Notes

USDT on Avalanche uses Tether-treasury-style premint. Sample address `0x5754…b949` is shared across Avalanche/Celo/Kaia USDT — likely a common Tether treasury endpoint.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_AVALANCHE_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1) — ⚠ ASYMMETRY (live)

- Labels macro: **YES** — avalanche is in `stablecoin_metrics_automatic_labels.sql:31` premint-only elif. Supply IS zeroed.
- Transfers macro: **NO** — avalanche falls into the default-EVM branch at [`agg_chain_stablecoin_transfers.sql:356-460`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql), but the `{% if chain in ("ethereum") %}` conditional at lines 381-386 gates premint reference to ethereum only. Avalanche transfers NOT tagged via the premint dim.

**Empirical live impact:** ~$361M/month of mint/burn flow on avalanche USDT being counted as regular P2P transfer volume in `fact_avalanche_stablecoin_metrics_all`. See [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) §2 + bug filing [#4568](https://github.com/Artemis-xyz/dbt/issues/4568).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
