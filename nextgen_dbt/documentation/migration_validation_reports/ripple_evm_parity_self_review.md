# Ripple (XRPL) — EVM-pattern Parity Self-Review

**PR:** #4053 (`feat(nextgen): onboard ripple + seed xrpl framework`)
**Author:** akhilvajjhala
**Reference VM:** `nextgen_dbt/models/core/evm/` + `nextgen_dbt/models/chains/evm/`
**Sibling non-EVM precedent:** SVM (Solana), TVM, MoveVM, Stellar.

## Verdict

**Pattern parity, not field-level parity.** XRPL is non-EVM (no smart-contract execution layer; account-number / IOU model rather than contract-address / ERC-20 model). The structural alignment with `core/evm/` follows the same shape as the prior non-EVM onboardings (SVM, TVM); divergences are VM-property, not implementation drift.

## Medallion structure parity

| Layer       | EVM                                              | XRPL (this PR)                                       | Aligned? |
|-------------|--------------------------------------------------|------------------------------------------------------|----------|
| RAW         | `chains/evm/{chain}/{source}/raw/`               | `chains/xrpl/ripple/sonarx/raw/`                     | yes      |
| BRONZE      | `chains/evm/{chain}/{source}/bronze/`            | `chains/xrpl/ripple/sonarx/bronze/`                  | yes      |
| GOLD (chain) | `chains/evm/{chain}/{source}/gold/`              | `chains/xrpl/ripple/sonarx/gold/`                    | yes      |
| `_all` cross-chain facts | `chains/evm/_all/fact_evm_*`             | `chains/xrpl/_all/fact_xrpl_*`                       | yes      |
| Per-VM core | `core/evm/`                                      | `core/xrpl/`                                         | yes      |
| Per-VM cube | `metrics/evm/cubes/agg_daily_evm_token_transfer_metrics` | `metrics/xrpl/cubes/agg_daily_xrpl_token_transfer_metrics` | yes      |

## Naming + materialization parity

- `fact_xrpl_*` cross-chain facts (mirrors `fact_evm_*`).
- `vw_xrpl_*_enriched` / `vw_xrpl_*_labeled` (mirrors `vw_evm_*_enriched` / `vw_evm_*_labeled`).
- `gold_ripple_*` chain-scoped views (mirrors `gold_{chain}_*` SVM precedent — non-EVM chains use the chain name in the gold view, not the VM).
- Materializations: bronze=incremental table, gold=view (with `contract: {enforced: true}`) — same as SVM precedent (Snowflake skips contract enforcement on views; documented and accepted in svm).
- Group: `xrpl_core` group in `_groups.yml` (mirrors `svm_core`, `tvm_core`).

## Intentional divergences (VM-property, NOT pattern drift)

### 1. Address representation: account number vs. contract address
- **EVM:** `contract_address` is a 0x-prefixed 20-byte hex hash → lowercased everywhere.
- **XRPL:** `contract_address` is the *issuer's account address* (Base58 `r...`, case-sensitive). A single XRPL issuer mints many distinct IOUs (different `currency` codes), so the natural-key for a token is `(issuer_address, symbol)`, NOT `contract_address` alone.
- **Implications:**
  - `bronze_protocol_contracts.sql` gates `LOWER()` on `vm_type` so xrpl/svm/tvm/stellar preserve case (Issue #4075 fleet fix).
  - `metric_hash` in `agg_daily_xrpl_token_transfer_metrics` drops `lower(contract_address)` AND includes `token_symbol` to handle the issuer-mints-many-tokens shape. Cross-chain dashboards aggregating on `contract_address` alone will undercount XRPL — documented in cube schema.yml.
  - All join keys to `gold_protocol_contracts` are case-preserving on both sides — no `lower()` in xrpl enriched/labeled views.

### 2. No protocol-level mint/burn for IOUs
- **EVM:** ERC-20 `Transfer(0x0, to, amt)` = mint; `Transfer(from, 0x0, amt)` = burn. Detected at bronze.
- **XRPL:** No mint/burn opcode for IOUs. Issuance happens via issuer-mediated TrustSet payments — analytical reconstruction, not protocol-emit. Deferred to follow-up.
- **Implications:**
  - `is_supply_increase_mint` / `is_supply_decrease_burn` hardcoded `false` in `vw_xrpl_stablecoin_token_transfers_enriched.sql`.
  - Cube `mint_volume_*` / `burn_volume_*` always 0 today; schema-parity with EVM cube preserved (column shape identical, semantic gap documented in schema.yml column descriptions). Auto-flips when issuer-mediated detection lands.

### 3. EOA detection
- **EVM:** `eoa_addresses.sql` distinguishes EOA from contract addresses via bytecode lookup.
- **XRPL:** Every account is signer-controlled — no smart-contract runtime. EOA detection is N/A. `vw_xrpl_stablecoin_token_transfers_labeled.sql` emits `is_from_wallet=NULL`, `is_to_wallet=NULL` (mirrors SVM precedent — SVM has program accounts but no EVM-style EOA distinction).

### 4. Pricing-source flow
- **EVM (post-#4387):** `vw_evm_token_transfers_enriched` LEFT JOIN `vw_coingecko_daily_token_observations_by_chain` (the new C-path).
- **XRPL (this PR):** Same — uses `vw_coingecko_daily_token_observations_by_chain` (post-swap from legacy `daily_token_prices_by_chain`).

### 5. Native asset row treatment
- **EVM:** Native ETH transfers in `fact_evm_native_transfers` (separate from `fact_evm_token_transfers`).
- **XRPL:** Native XRP and IOU transfers ride the same `fact_xrpl_token_transfers` (XRPL Payment object covers both). `is_native_xrp` flag distinguishes them. Stablecoin-scoped fact filters out native via the IS NULL contract_address criterion.

### 6. Sentinel preservation
- **EVM:** Composite PK uses `(transaction_hash, log_index)`.
- **XRPL:** Composite PK preserves `transfer_index = -999` as the "main transfer of the transaction" sentinel (vs. positionally-indexed sub-transfers within payment paths). Documented in gold schema.yml.

### 7. Warehouse pool
- **EVM:** `NEXTGEN_EVM_*` / `NEXTGEN_{CHAIN}_*` (chain-named for high-volume).
- **XRPL:** `NEXTGEN_RIPPLE_*` (chain-named, mirrors `NEXTGEN_SOLANA_*` for SVM). Joanna flagged that a future VM-named rename (`NEXTGEN_XRPL_*`) is a possible direction; not blocking — consistent with current SVM pattern.

### 8. metric_hash composition
- **EVM cube:** MD5 of `(block_date, artemis_chain_id, lower(contract_address), token_symbol, token_asset_class, labeled_transfer_type)`.
- **XRPL cube:** MD5 of `(block_date, artemis_chain_id, contract_address, token_symbol, token_asset_class, labeled_transfer_type)` — `lower()` dropped (case-sensitive Base58); `token_symbol` retained (mandatory for issuer-mints-many-IOUs). Mirrors SVM precedent.

## Coverage check vs. EVM core

| EVM core file | XRPL equivalent (this PR) | Notes |
|---------------|---------------------------|-------|
| `fact_evm_token_transfers.sql` | `chains/xrpl/_all/fact_xrpl_token_transfers.sql` | yes |
| `fact_evm_address_balances.sql` | `chains/xrpl/_all/fact_xrpl_address_balances.sql` | yes |
| `fact_evm_native_transfers.sql` | (folded into `fact_xrpl_token_transfers`, see Divergence #5) | intentional |
| `fact_evm_decoded_events.sql` | (none) | XRPL has no decoded-event analog (no smart-contract logs) |
| `eoa_addresses.sql` | (none) | see Divergence #3 |
| `vw_evm_token_transfers_enriched.sql` | `vw_xrpl_stablecoin_token_transfers_enriched.sql` | yes (stablecoin-scoped per SVM precedent) |
| `vw_evm_token_transfers_labeled.sql` | `vw_xrpl_stablecoin_token_transfers_labeled.sql` | yes |
| `vw_evm_address_balances_enriched.sql` | (deferred) | follow-up; only stablecoin transfers cube ships in this PR |
| `vw_evm_address_balances_labeled.sql` | (deferred) | follow-up |
| `vw_evm_current_balances.sql` | (deferred) | follow-up |
| `vw_evm_transactions_enriched.sql` | (deferred — `gold_ripple_transactions` exists; enrichment is follow-up) | follow-up |

## Test parity

- `dbt_utils.unique_combination_of_columns` + `expression_is_true(transfer_volume_usd >= 0)` — same as EVM cube.
- Recency tests (warn @ 2 days, error @ 3 days) — same.
- mint_volume_usd invariant — adapted to XRPL's hardcoded-false posture (guards the auto-flip).

## Open follow-ups (filed separately, not blocking)

- Stablecoin contract seed (5 issuers) → in PR #4340 (Joanna); merge-order coordination required.
- Issuer-mediated mint/burn detection (TrustSet-payment-to-issuer).
- Treasury/bridge classification in `gold_protocol_contracts` for XRPL.
- Dagster freshness sensor for SONARX_XRP shares — gokustats #5465 (not dbt).
- Address balance enriched / labeled / current-balance views for XRPL.
- NEXTGEN_RIPPLE_* warehouses for prod backfill.

## Sign-off

Pattern parity holds. All non-aligned fields are explainable as VM-property differences with documented rationale and downstream-visible schema.yml notes for analyst dashboards.
