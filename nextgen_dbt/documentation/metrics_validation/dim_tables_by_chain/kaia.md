# Dim tables — kaia

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for kaia.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_KAIA_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/kaia/fact_kaia_stablecoin_premint_addresses.sql`](../../../../models/staging/kaia/fact_kaia_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0xd077a400968890eacc75cdc901f0356c943e4fdb` | USDT | Tether | 1 | `0x5754284f345afc66a98fbb0a0afe71e0f007b949` | premint |

## Notes

USDT on Kaia uses Tether-treasury-style premint. Sample address shared with Avalanche/Celo USDT.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_KAIA_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`kaia`).
- Transfers macro: **YES** — `agg_chain_stablecoin_transfers.sql:290` celo/kaia/aptos/sei/katana/near branch.

Symmetric coverage; no asymmetry. Dim table uses chain-specific warehouse override (`snowflake_warehouse='KAIA'`).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
