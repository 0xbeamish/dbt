# Dim tables — polygon

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for polygon.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage + asymmetry status — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_POLYGON_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/polygon/fact_polygon_stablecoin_premint_addresses.sql`](../../../../models/staging/polygon/fact_polygon_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0x00000000efe302beaa2b3e6e1b18d08d69a9012a` | AUSD | Agora | 1 | `0xa02318f858128c8d2048ef47171249e9b4a0deda` | premint |

## Notes

AUSD (Agora) on Polygon at the same address as Katana/Avalanche/Mantle/Monad. Polygon has only 1 premint address vs Katana's 3 — different mint endpoints used per chain.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_POLYGON_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1) — ⚠ ASYMMETRY (dormant)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`polygon`).
- Transfers macro: **NO** — polygon falls into the default-EVM branch but premint reference is gated by `{% if chain in ("ethereum") %}` at lines 381-386. Polygon transfers NOT tagged via the premint dim.

**Current empirical state:** premint address holds $0.00026 (dust) supply with 0 transfers in 30d. Code-level asymmetry exists but doesn't materialize in current data. Sister bug to avalanche (#4568) — share fix. See [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) §3.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
