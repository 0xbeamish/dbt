# Dim tables — solana

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for solana.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_SOLANA_STABLECOIN_PREMINT_ADDRESSES` | 18 | [`../../../../models/staging/solana/fact_solana_stablecoin_premint_addresses.sql`](../../../../models/staging/solana/fact_solana_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `epjfwdd5aufqssqem2qn1xzybapc8g4weggkzwytdt` | USDC | Circle (SPL) | 8 | `7vhufjhwu2cuexkjcjrzhqpj2oyguptwkl2a2for4b` | premint |
| `es9vmfrzacermjfrf4h2fyd4kconky11mcce8benwn` | USDT | Tether (SPL) | 3 | `99pfykufeupvuzvsgsmc2vn47fafstrkbmxgnxg13t` | premint |
| `hzwqbkzw8hxmn6bf2yfznrht3c2ixxzpkcfu7ubedk` | (SPL stablecoin) | (unknown — TBD by Peter) | 5 | `89ljss8wp3eznckcs8acxngqaeuyhuyge4stkfwngr` | premint |
| `ausd1jcccyplybk1ynvpwshqsrz46dxwomnin4n2ue` | AUSD | Agora (SPL) | 2 | `5ewbgcre581igmdwevvtzpugvanewpz4jfmkljpd3e` | premint |

## Notes

Solana has the **biggest non-ETH premint surface** in the inventory — 18 rows across 4 contracts. Per `agg_chain_stablecoin_transfers.sql` lines 165-289 Solana uses a UNION-3-cases pattern (mint instructions + burn instructions + transfers between premint and non-premint addresses). When the SVM parity cube lands, expect USDe-shape drift on at least 1-2 of these 4 contracts — particularly the USDC and AUSD contracts which have the most premint addresses. Token mint addresses are SPL token mints (Solana addresses, not 0x-prefixed).

## Snowflake source-of-truth query

```sql
SELECT LOWER(contract_address) AS contract_address,
       COUNT(*) AS n_addresses,
       ANY_VALUE(LOWER(premint_address)) AS sample_address
FROM PC_DBT_DB.PROD.FACT_SOLANA_STABLECOIN_PREMINT_ADDRESSES
GROUP BY 1
ORDER BY n_addresses DESC;
```

Last verified: 2026-05-14 by Lens 3 sweep (Joanna). Reproduction script: `~/farm-artemis-data/joanna/projects/dbt/cross_chain_premint_sweep.py`.

## Macro coverage status (Lens 1)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`solana`).
- Transfers macro: **YES** — `agg_chain_stablecoin_transfers.sql:165-289` solana branch (3-case split).

Symmetric coverage; no asymmetry.

### Solana 3-case detail (Lens 1)

- **CASE 1 (lines 167-198):** mints into non-premint addresses (from `fact_token_mint_actions`).
- **CASE 2 (lines 200-232):** burns from non-premint addresses (from `fact_token_burn_actions`).
- **CASE 3 (lines 234-289):** transfers between premint and non-premint addresses — from-premint = `is_mint=TRUE` (quasi-mint), to-premint = `is_burn=TRUE` (quasi-burn).

Premint dim referenced at lines 195, 207, 229, 247, 250, 254, 258, 261 — densest premint-reference branch in the macro.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
