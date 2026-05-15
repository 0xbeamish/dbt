# Dim tables — sui

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for sui.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage + custom-model note — both filled. Symbol resolution: AUSD (Agora) — per `2053d08c1e2bd02791056171aab0fd12bd7cd7efad2ab8f6b9c8902f14df2ff2::ausd::AUSD` Move-language type identifier.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_SUI_STABLECOIN_PREMINT_ADDRESSES` | 2 | [`../../../../models/staging/sui/fact_sui_stablecoin_premint_addresses.sql`](../../../../models/staging/sui/fact_sui_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0x2053d08c1e2bd02791056171aab0fd12bd7cd7ef` | (stablecoin TBD) | (unknown — TBD by Peter) | 2 | `0x0e9701736a20df4dce1d481f417b8666c8c9bbd9` | premint |

## Notes

Sui has 1 contract × 2 premint addresses. Symbol resolution TBD by Peter (Lens 1) — protocol_contracts_seed has Sui chain entries to grep.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_SUI_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`sui`).
- Transfers macro: **YES via custom model** — sui has a custom transfers model at [`../../models/staging/sui/fact_sui_stablecoin_transfers.sql`](../../../../models/staging/sui/fact_sui_stablecoin_transfers.sql), NOT a wrapper of `agg_chain_stablecoin_transfers`. The custom model inlines is_mint/is_burn detection using the sui premint dim directly:

```sql
case
    when lower(to_address) in (
        select distinct (lower(premint_address))
        from {{ ref("fact_sui_stablecoin_premint_addresses") }}
    )
    or from_address = '0x0000000000000000000000000000000000000000000000000000000000000000'
    then TRUE
    else FALSE
end as is_burn
```

Effectively symmetric coverage despite sui NOT appearing in any macro elif. Sui is NOT in the asymmetry set — confirmed in [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) §4.

Full Sui contract identifier: `0x2053d08c1e2bd02791056171aab0fd12bd7cd7efad2ab8f6b9c8902f14df2ff2::ausd::AUSD` (Move-language `<package>::<module>::<type>` format — AUSD by Agora).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
