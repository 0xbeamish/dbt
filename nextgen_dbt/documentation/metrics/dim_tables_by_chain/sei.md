# Dim tables — sei

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for sei.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage + asymmetry status — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_SEI_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/sei/fact_sei_stablecoin_premint_addresses.sql`](../../../../models/staging/sei/fact_sei_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0xff12470a969dd362eb6595ffb44c82c959fe9acc` | USDa | Usual Money | 1 | `0x1414e53bb41ad71aa866ea23d57f805e33316d38` | premint |

## Notes

USDa (Usual Money's yield-bearing stablecoin) on Sei. 18 decimals (vs USDT/USDC 6) — confirm decimal handling in any per-row diff. Single premint endpoint — Usual's minting contract.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_SEI_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1) — ⚠ ASYMMETRY (minor)

- Labels macro: **NO** — sei is NOT in `stablecoin_metrics_automatic_labels.sql:31` premint-only elif. Supply NOT zeroed.
- Transfers macro: **YES** — `agg_chain_stablecoin_transfers.sql:290` celo/kaia/aptos/sei/katana/near branch DOES include sei.

**Empirical live impact:** ~$897 fake circulating supply on sei. Minor absolute but the pattern is identical to the more severe arbitrum case. See [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) §1 + bug filing [#4569](https://github.com/Artemis-xyz/dbt/issues/4569).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
