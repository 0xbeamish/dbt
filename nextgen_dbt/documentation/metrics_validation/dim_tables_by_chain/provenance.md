# Dim tables — provenance

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for provenance.

**Status:** Lens 3 (Joanna) per-contract breakdown (0 rows) AND Lens 1 (Peter) macro coverage — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_PROVENANCE_STABLECOIN_PREMINT_ADDRESSES` | 0 | [`../../../../models/staging/provenance/fact_provenance_stablecoin_premint_addresses.sql`](../../../../models/staging/provenance/fact_provenance_stablecoin_premint_addresses.sql) |
| `PC_DBT_DB.PROD.FACT_PROVENANCE_STABLECOIN_BRIDGE_ADDRESSES` | 0 | [`../../../../models/staging/provenance/fact_provenance_stablecoin_bridge_addresses.sql`](../../../../models/staging/provenance/fact_provenance_stablecoin_bridge_addresses.sql) |

## Per-contract breakdown

_No contracts registered._

## Notes

Provenance dim tables exist but are empty (0 rows). Schema present for future activation but no stablecoin contracts registered yet.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_PROVENANCE_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1)

- Labels macro: **N/A** — provenance is in the default pass-through branch at `stablecoin_metrics_automatic_labels.sql:37-39`. No zeroing.
- Transfers macro: **N/A** — provenance is not in any explicit branch; falls through to the default ETH-style Flipside branch where it would error due to no source mapping at lines 431-447. Indicates provenance does NOT consume this macro; uses a different transfers path (likely custom model — to be confirmed by Samir or Joanna).

Forward-coverage: schema contract exists; no live methodology yet.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
