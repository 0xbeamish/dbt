# Dim tables — aptos

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for aptos.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_APTOS_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/aptos/fact_aptos_stablecoin_premint_addresses.sql`](../../../../models/staging/aptos/fact_aptos_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0x357b0b74bc833e95a115ad22604854d6b0fca151` | USDT | Tether (Aptos move-token) | 1 | `0xd5b71ee4d1bad5cb7f14c880ee55633c7befcb73` | premint |

## Notes

USDT on Aptos uses Tether-treasury-style premint (single address).

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_APTOS_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1)

- Labels macro: **YES** — included in `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`aptos`).
- Transfers macro: **YES** — included in `agg_chain_stablecoin_transfers.sql:290` celo/kaia/aptos/sei/katana/near branch.

Symmetric coverage; no asymmetry.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
