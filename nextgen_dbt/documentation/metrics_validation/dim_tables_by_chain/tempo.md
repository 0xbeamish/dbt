# Dim tables — tempo

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for tempo.

**Status:** Lens 3 (Joanna) per-contract breakdown (0 rows) AND Lens 1 (Peter) verbatim SQL + macro coverage — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_TEMPO_STABLECOIN_PREMINT_ADDRESSES` | 0 | [`../../../../models/staging/tempo/fact_tempo_stablecoin_premint_addresses.sql`](../../../../models/staging/tempo/fact_tempo_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

_No contracts registered._

## Notes

Tempo dim table exists but is empty (0 rows). Schema present for future activation.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_TEMPO_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Verbatim from dim-table SQL (Lens 1)

The tempo dim table is **intentionally empty** — the SQL filters with `where 1=0`:

```sql
{{ config(materialized="table", snowflake_warehouse='NEXTGEN_TEMPO_SMALL') }}
select premint_address
from
    (
        values
            ('0x0000000000000000000000000000000000000000')
    ) as results(premint_address)
where 1=0
```

Forward-coverage table — exists for the schema-contract but no premint addresses registered yet. Tempo is a new chain.

## Macro coverage status (Lens 1)

- Labels macro: **N/A** — tempo is in the default pass-through branch at `stablecoin_metrics_automatic_labels.sql:37-39`. No zeroing (but no rows to zero either).
- Transfers macro: **N/A** — tempo is in the no-dim `mantle/sonic/hyperevm/arbitrum/linea/plasma/monad/tempo` branch at `agg_chain_stablecoin_transfers.sql:329-355`. `is_mint = from='0x0...'` only.

Forward-coverage: when tempo gains premint addresses, the dim table needs to be populated AND tempo needs to be added to both macro elifs.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
