# Dim tables — katana

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for katana.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_KATANA_STABLECOIN_PREMINT_ADDRESSES` | 3 | [`../../../../models/staging/katana/fact_katana_stablecoin_premint_addresses.sql`](../../../../models/staging/katana/fact_katana_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0x00000000efe302beaa2b3e6e1b18d08d69a9012a` | AUSD | Agora | 3 | `0xa02318f858128c8d2048ef47171249e9b4a0deda` | premint |

## Notes

AUSD (Agora) is a multi-chain stablecoin deployed at the same address `0x00000000efe302beaa2b3e6e1b18d08d69a9012a` on Katana, Polygon, Avalanche, Mantle, Monad. Katana has 3 premint addresses (more than Polygon's 1 for the same contract) — implies Katana has a more contract-mediated mint flow than Polygon.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_KATANA_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`katana`).
- Transfers macro: **YES** — `agg_chain_stablecoin_transfers.sql:290` celo/kaia/aptos/sei/katana/near branch.

Symmetric coverage; no asymmetry. Dim table uses chain-specific warehouse override (`snowflake_warehouse='KATANA'`).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
