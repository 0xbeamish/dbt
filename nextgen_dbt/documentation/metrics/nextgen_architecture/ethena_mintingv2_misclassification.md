# Ethena MintingV2 misclassification — anchor case

> **⚠️ Status (2026-05-20):** Partially resolved. Two of three flagged misclassifications have been corrected in `protocol_contracts_seed.csv`:
> - ✅ `protocol_code` updated from `'unknown'` to `'ethena'`.
> - ✅ `contract_subtype` updated from `'treasury'` to `'minter'`.
> - 📌 `contract_type` deliberately stayed as `'treasury'` per Chris's ratify (terminology: keep `'premint'` for backward-compat; treat `'treasury'` + subtype as canonical EVM pattern). The address IS picked up by the Phase 3 Option B anti-join because `'treasury'` is in `scrubbed_exclusion_contract_types()`.
>
> The +29.64% USDe drift unblock is now delivered via the Phase 3 Option B two-filter anti-join (`is_from_address_circulating` + `is_to_address_circulating` on `vw_evm_token_transfers_enriched.sql`), not via the original "single-row remediation" path proposed below. See [`../decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md`](../decisions/2026-05-19-phase3-option-b-two-filter-antijoin.md).

**Purpose:** the row-level gap that drives +29.64% USDe drift. Single contract; specific row in `gold_protocol_contracts`; misclassified protocol attribution + contract type.

**Source:** Bolton Lens 2 — anchor-case row-level audit.

---

## Contract

`0x5d3a1ff2b6bab83b63cd9ad0787074081a52ef34` — Ethena MintingV2 (per Joanna's row-level trace).

## Query

Read-only Snowflake:

```sql
SELECT chain, contract_address, protocol_code, contract_type, contract_subtype,
 asset_class, token_symbol, is_active, is_current
FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS
WHERE LOWER(contract_address) = '0x5d3a1ff2b6bab83b63cd9ad0787074081a52ef34'
 AND is_current = TRUE;
```

## Result

| chain | protocol_code | contract_type | contract_subtype | asset_class | token_symbol |
|---|---|---|---|---|---|
| **ethereum** | **unknown** | **treasury** | **treasury** | (NULL) | (NULL) |
| mantle | ethena | token | erc20 | stablecoin | USDe |
| plasma | ethena | token | erc20 | stablecoin | USDe |
| hyperevm | ethena | token | erc20 | stablecoin | USDe |

## Gap analysis

The Ethereum row is misclassified on 3 axes:

1. **`protocol_code='unknown'`** — wrong. Should be `'ethena'`.
2. **`contract_type='treasury'`** — debatable. `'treasury'` IS picked up by the EVM enriched view's `('treasury', 'bridge')` predicate, so the row DOES flag as a reserve-style address. BUT:
 - Legacy semantic is "premint" (FROM=mint, TO=burn) — explicit signal that this is a mint-burn module, not a passive treasury.
 - Nextgen treatment via `'treasury'` collapses to `reserve_release`/`reserve_deposit` downstream — not `mint`/`burn`.
 - Downstream `labeled_transfer_type` taxonomy doesn't preserve the premint-specific semantic.
3. **`contract_subtype='treasury'`** — imprecise. Should be `'minter'` (already in the enum per `gold/schema.yml:96` — "For treasuries: reserve/primary_reserve/minter/protocol_owned_liquidity") OR a new subtype like `'mint_burn_module'`.

## Cross-chain consistency note

Same address (`0x5d3a1ff2. .ef34`) has 4 rows across 4 chains. Mantle/plasma/hyperevm rows correctly classify it as the **USDe token contract** under `protocol_code='ethena'`. Ethereum row is the **MintingV2 module** — different semantic per chain due to deterministic-deploy cross-chain reuse. All 4 rows could legitimately exist (different roles per chain). The Ethereum row is still misclassified — but not via address confusion, via classification gap.

## Cross-check with legacy

Per Joanna's row-level trace, legacy `ethereum.premint_addresses` (file: `models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`) contains this address. The nextgen equivalent should be `gold_protocol_contracts.contract_type='premint'` for `(chain='ethereum', contract_address='0x5d3a1ff2. .ef34', protocol_code='ethena')`. Today: missing.

## Required fix (single-row remediation)

Seed-CSV addition to `protocol_contracts_seed.csv`:

```csv
chain,contract_address,protocol_code,contract_type,contract_subtype,asset_class,token_symbol
ethereum,0x5d3a1ff2b6bab83b63cd9ad0787074081a52ef34,ethena,premint,minter,,
```

Plus consumer-side update to `vw_evm_token_transfers_enriched.sql` so the EVM enriched view filters on `contract_type='premint'` (see [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md)).

This single-row + consumer-update unlocks USDe parity for the comparison view's `stablecoin_transfer_volume_all` metric on the +29.64% drift driver.

## Cross-references

- Schema definition: [`schema.md`](schema.md)
- Data coverage gap (broader pattern): [`data_coverage_gaps.md`](data_coverage_gaps.md)
- Cross-VM filter inconsistency (consumer-side fix): [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md)
- Recommended fix shape: [`option_x_recommendation.md`](option_x_recommendation.md)
- Legacy dim-table reference: [`../dim_tables_by_chain/ethereum.md`](../dim_tables_by_chain/ethereum.md)
