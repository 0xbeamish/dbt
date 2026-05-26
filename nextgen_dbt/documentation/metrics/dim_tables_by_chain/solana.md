# Dim tables — solana

**Purpose:** legacy premint/bridge dim-table file references + per-contract breakdown for solana.

**Status:** Lens 3 (Joanna) per-contract breakdown AND Lens 1 (Peter) macro coverage — both filled. Crosswalk coverage closure (2026-05-25) via `/expand-stablecoin-universe solana` — see "§ EURC shared-authority gap closure" below.

---

## Tables

| Table | rows | Source file (file-of-record link) |
|---|---:|---|
| `PC_DBT_DB.PROD.FACT_SOLANA_STABLECOIN_PREMINT_ADDRESSES` | 18 | [`../../../../models/staging/solana/fact_solana_stablecoin_premint_addresses.sql`](../../../../models/staging/solana/fact_solana_stablecoin_premint_addresses.sql) |

## Per-contract breakdown

| Contract | Symbol | Issuer | n addresses | Sample address | Type |
|---|---|---|---:|---|---|
| `epjfwdd5aufqssqem2qn1xzybapc8g4weggkzwytdt1v` | USDC | Circle (SPL) | 8 | `7vhufjhwu2cuexkjcjrzhqpj2oyguptwkl2a2for4bme` | premint |
| `es9vmfrzacermjfrf4h2fyd4kconky11mcce8benwnyb` | USDT | Tether (SPL) | 3 | `99pfykufeupvuzvsgsmc2vn47fafstrkbmxgnxg13tdt` | premint |
| `hzwqbkzw8hxmn6bf2yfznrht3c2ixxzpkcfu7ubedktr` | EURC | Circle (SPL) | 5 | `89ljss8wp3eznckcs8acxngqaeuyhuyge4stkfwngrt3` | premint |
| `ausd1jcccyplybk1ynvpwshqsrz46dxwomnin4n2ueb9` | AUSD | Agora (SPL) | 2 | `5ewbgcre581igmdwevvtzpugvanewpz4jfmkljpd3eki` | premint |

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

Last verified: 2026-05-14 by Lens 3 sweep (Joanna)..

## Macro coverage status (Lens 1)

- Labels macro: **YES** — `stablecoin_metrics_automatic_labels.sql:31` premint-only elif (`solana`).
- Transfers macro: **YES** — `agg_chain_stablecoin_transfers.sql:165-289` solana branch (3-case split).

Symmetric coverage; no asymmetry.

### Solana 3-case detail (Lens 1)

- **CASE 1 (lines 167-198):** mints into non-premint addresses (from `fact_token_mint_actions`).
- **CASE 2 (lines 200-232):** burns from non-premint addresses (from `fact_token_burn_actions`).
- **CASE 3 (lines 234-289):** transfers between premint and non-premint addresses — from-premint = `is_mint=TRUE` (quasi-mint), to-premint = `is_burn=TRUE` (quasi-burn).

Premint dim referenced at lines 195, 207, 229, 247, 250, 254, 258, 261 — densest premint-reference branch in the macro.

## EURC shared-authority gap closure (2026-05-25)

Surfaced by `/expand-stablecoin-universe solana --dry-run`: legacy `fact_solana_stablecoin_premint_addresses` had 18 rows; nextgen crosswalk had 16. Two missing pairs — Circle's USDC/EURC shared mint authority and shared treasury, where the existing nextgen crosswalk rows recorded the USDC linkage but not the parallel EURC linkage, despite the notes column on the USDC rows literally reading "Circle USDC/EURC shared mint authority" / "Circle USDC/EURC shared treasury".

Per `protocol_contracts_unified_design.md` §2.B (multi-token bridges → N crosswalk rows per address), the same address holding multiple linked tokens must be represented as N separate `(address, linked_token_address)` rows. Closure rows added:

| Address (premint holder) | Linked token (new pair) | relationship_type | source_identifier | Notes |
|---|---|---|---|---|
| `7vhufjhwu2cuexkjcjrzhqpj2oyguptwkl2a2for4bme` | EURC (`hzwqbkzw8hxmn6bf2yfznrht3c2ixxzpkcfu7ubedktr`) | `token_issuer_held` | `migrated_from_legacy_premint_addresses` | Circle USDC/EURC shared mint authority — EURC pair |
| `ccg5melp6b7maxmecmucmkoey9x37sj5wk7r97k9hjl9` | EURC (`hzwqbkzw8hxmn6bf2yfznrht3c2ixxzpkcfu7ubedktr`) | `token_issuer_held` | `migrated_from_legacy_premint_addresses` | Circle USDC/EURC shared treasury — EURC pair |

Both addresses retain their pre-existing USDC crosswalk rows (`migrated_from_parent_column`) untouched — append-only. The 2 new EURC rows carry a distinct `source_identifier` (`migrated_from_legacy_premint_addresses`) because they translate from a different legacy source: `fact_solana_stablecoin_premint_addresses` rather than the dim's retired `parent_contract_address` column. Mixed `source_identifier` values across the seed are the documented convention — the seed already carries 8+ distinct values to mark different audit / migration batches.

Expected drift impact: small `_scrubbed` circulating-supply reduction for EURC on solana to match legacy `stablecoin_metrics_automatic_labels.sql` zeroing semantics. To verify, post-merge query `CORE.QUALITY_HUB` for the chain × EURC pair and confirm `status_legacy_vs_scrubbed` tightens.

## Cross-references

- Cross-chain inventory: [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
- Drift correlation: [`../cross_chain_anchor/drift_correlation.md`](../cross_chain_anchor/drift_correlation.md)
- Methodology overview: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md)
- Per-chain coverage matrix: [`../legacy_methodology/per_chain_coverage_matrix.md`](../legacy_methodology/per_chain_coverage_matrix.md)
