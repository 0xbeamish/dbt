# Dim tables — tron

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for tron.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_TRON_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/tron/fact_tron_stablecoin_premint_addresses.sql`](../../../../models/staging/tron/fact_tron_stablecoin_premint_addresses.sql) |
| `PC_DBT_DB.PROD.FACT_TRON_STABLECOIN_BRIDGE_ADDRESSES` | 1 | [`../../../../models/staging/tron/fact_tron_stablecoin_bridge_addresses.sql`](../../../../models/staging/tron/fact_tron_stablecoin_bridge_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t` | USDT | Tether (TRC-20) | 1 | `tkhuvq1okvrucglvqvexfs6dawkv6fqgfs` | premint |
| `tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t` | USDT | Tether (TRC-20) | 1 | `tt1dyeqxaajkt6uhvyfwuxbxknaxnbudtk` | bridge |

## Notes

USDT on Tron uses TRC-20 base58 addresses. Same contract has both 1 premint and 1 bridge entry. Tron-specific zero address (`T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb`) is used as the "from `0x0`" equivalent per `agg_chain_stablecoin_transfers.sql` line 82.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_TRON_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1)

Tron is one of two chains (with ETH) that has FULL bridge + premint coverage in both macros:

- Labels macro: **YES (both bridge + premint)** — `stablecoin_metrics_automatic_labels.sql:12-30` ETH/tron branch UNIONs both dim tables.
- Transfers macro: **YES (both bridge + premint)** — `agg_chain_stablecoin_transfers.sql:72-121` tron branch. Tron-specific canonical mint address `T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb` (not `0x0...`) plus both dim tables referenced.

Symmetric coverage; no asymmetry. Tron is the canonical non-EVM full-coverage chain.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
