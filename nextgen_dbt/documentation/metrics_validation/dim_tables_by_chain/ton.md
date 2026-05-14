# Dim tables — ton

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for ton.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_TON_STABLECOIN_PREMINT_ADDRESSES` | 1 | [`../../../../models/staging/ton/fact_ton_stablecoin_premint_addresses.sql`](../../../../models/staging/ton/fact_ton_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `0:b113a994b5024a16719f69139328eb759596c38a` | USDT | Tether (TON jetton) | 1 | `0:23fa979918f1fe702db9100bf843e87c7015eccd` | premint |

## Notes

USDT on TON uses jetton-style contracts (`0:` prefix is TON's workchain ID + address format). Single premint endpoint — Tether's TON treasury jetton-master.

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_TON_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`ton`).
- Transfers macro: **YES** — `agg_chain_stablecoin_transfers.sql:124-164` ton branch. `type = 'mint'` OR from-address-in-premint → is_mint; `type = 'burn'` OR to-address-in-premint → is_burn.

Symmetric coverage; no asymmetry. TON uses workchain-prefixed address format (`0:` denotes basechain).

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
