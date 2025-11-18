## Unification Layer Migration Status

This document tracks unification-layer migration status for chains enumerated in `seeds/chain_agnostic_ids.csv`.  
Provider classification comes from `models/__global__sources.yml`, chain-specific `__<chain>__sources.yml`, and usage of `clean_flipside_*`, `clean_dune_*`, and `clean_goldsky_*` macros.

### Legend

- **Status**
  - **Completed**: All unified models from the guide exist for the EVM pipeline (events, decoded events, token transfers, native token transfers, transfers union, address credits/debits/balances). Legacy `_by_token` tables are either absent or only kept for compatibility.
  - **Partial**: Some unified pieces exist, but key models (especially `fact_<chain>_native_token_transfers`, `fact_<chain>_transfers`, or `fact_<chain>_address_*`) are missing or still rely on legacy `_by_token` patterns.
  - **Not started (EVM)**: No unified events / decoded / token / native / transfers models exist; pipeline still uses legacy `_by_token` or bespoke models.
  - **N/A (Non‑EVM / custom)**: Current guide (Flipside/Dune/Goldsky EVM pipeline) does not directly apply; chain uses a bespoke non‑EVM or hybrid pipeline.

- **Guide steps referenced**
  - **(2) Events & decoded events** – `fact_<chain>_events`, `fact_<chain>_decoded_events`.
  - **(3) Token transfers** – `fact_<chain>_token_transfers`.
  - **(4) Native token transfers** – `fact_<chain>_native_token_transfers` (specifically this name; older `*_native_transfers` are treated as legacy).
  - **(5) Address credits/debits** – `fact_<chain>_address_credits`, `fact_<chain>_address_debits`.
  - **(6) Address balances** – `fact_<chain>_address_balances` via `evm_address_balances('<chain>')`.
  - **(7) Transfers union** – `fact_<chain>_transfers` via `transfers('<chain>', '<chain_agnostic_id>')`.

---

## EVM Chains (from `chain_agnostic_ids.csv`)

### ethereum (eip155:1)

- **Provider**: Flipside (`ETHEREUM_FLIPSIDE`).
- **Status**: **Partial**.
- **What exists**
  - `fact_ethereum_events`, `fact_ethereum_decoded_events`, `fact_ethereum_token_transfers`, `fact_ethereum_native_token_transfers`.
  - `fact_ethereum_address_credits`, `fact_ethereum_address_debits`, `fact_ethereum_address_balances`, plus legacy `_by_token` balances.
- **Remaining work**
  - Add `fact_ethereum_transfers` using the shared `transfers('ethereum', <chain_agnostic_id>)` macro and wire downstream consumers.
  - Audit and gradually deprecate `_by_token` models once downstream usage is migrated to `fact_ethereum_address_*` and `fact_ethereum_transfers`.

### arbitrum (eip155:42161)

- **Provider**: Flipside (`ARBITRUM_FLIPSIDE`).
- **Status**: **Partial**.
- **What exists**
  - `fact_arbitrum_events` uses `clean_flipside_evm_events('arbitrum', realtime=True)`.
  - `fact_arbitrum_decoded_events`, `fact_arbitrum_token_transfers`.
  - Legacy `_by_token` address models: `fact_arbitrum_address_balances_by_token`, `fact_arbitrum_address_credit_by_token`, `fact_arbitrum_address_debit_by_token`.
- **Remaining work**
  - Add `fact_arbitrum_native_token_transfers` using the appropriate native transfer macro (Flipside) and Coingecko ID.
  - Introduce `fact_arbitrum_address_credits`, `fact_arbitrum_address_debits`, `fact_arbitrum_address_balances` via `evm_address_credits/debits/balances('arbitrum')` and move consumers off `_by_token` tables.
  - Add `fact_arbitrum_transfers` using `transfers('arbitrum', <chain_agnostic_id>)`.

### optimism (eip155:10)

- **Provider**: Flipside (`OPTIMISM_FLIPSIDE`).
- **Status**: **Partial**.
- **What exists**
  - `fact_optimism_events`, `fact_optimism_decoded_events`, `fact_optimism_token_transfers`.
  - Legacy native model `fact_optimism_native_transfers` (pre‑`*_native_token_transfers` naming).
  - Legacy `_by_token` address models: `fact_optimism_address_balances_by_token`, `fact_optimism_address_credit_by_token`, `fact_optimism_address_debit_by_token`.
- **Remaining work**
  - Migrate native flows to a canonical `fact_optimism_native_token_transfers` using the shared native transfer macro and verify source wiring.
  - Add unified `fact_optimism_address_credits`, `fact_optimism_address_debits`, `fact_optimism_address_balances` using `evm_address_*` macros.
  - Add `fact_optimism_transfers` via `transfers('optimism', <chain_agnostic_id>)` and migrate downstream models off legacy address `_by_token` tables.

### polygon (eip155:137)

- **Provider**: Flipside (`POLYGON_FLIPSIDE`).
- **Status**: **Partial**.
- **What exists**
  - `fact_polygon_events`, `fact_polygon_decoded_events`, `fact_polygon_token_transfers`.
  - P2P native and stablecoin flows, but no unified `fact_polygon_native_token_transfers`.
  - Legacy `_by_token` address models: `fact_polygon_address_balances_by_token`, `fact_polygon_address_credit_by_token`, `fact_polygon_address_debit_by_token`.
- **Remaining work**
  - Add `fact_polygon_native_token_transfers` using the shared native transfer macro (Flipside).
  - Create unified `fact_polygon_address_credits`, `fact_polygon_address_debits`, `fact_polygon_address_balances` using `evm_address_*('polygon')`.
  - Add `fact_polygon_transfers` via `transfers('polygon', <chain_agnostic_id>)` and deprecate `_by_token` models as downstream usage is migrated.

### avalanche (eip155:43114)

- **Provider**: Flipside (`AVALANCHE_FLIPSIDE`).
- **Status**: **Partial**.
- **What exists**
  - `fact_avalanche_events`, `fact_avalanche_decoded_events`, `fact_avalanche_token_transfers`.
  - Unified address flows and balances: `fact_avalanche_address_credits`, `fact_avalanche_address_debits`, `fact_avalanche_address_balances` alongside `_by_token` variants.
- **Remaining work**
  - Add `fact_avalanche_native_token_transfers` using the native transfer macro.
  - Add `fact_avalanche_transfers` via `transfers('avalanche', <chain_agnostic_id>)`.
  - Optionally phase out `_by_token` models once the unified address pipeline and transfers table are the canonical sources.

### bsc (eip155:56)

- **Provider**: Flipside (`BSC_FLIPSIDE`).
- **Status**: **Partial / near‑complete reference implementation**.
- **What exists**
  - `fact_bsc_events` (via `clean_flipside_evm_events('bsc')`), `fact_bsc_decoded_events`.
  - `fact_bsc_token_transfers`, `fact_bsc_native_token_transfers`, `fact_bsc_transfers`.
  - Unified address flows and balances: `fact_bsc_address_credits`, `fact_bsc_address_debits`, `fact_bsc_address_balances`, plus legacy `_by_token` tables.
- **Remaining work**
  - Audit downstream models still reading `_by_token` tables and migrate them to unified `fact_bsc_address_*` and `fact_bsc_transfers`.
  - Once validated, deprecate or clearly mark `_by_token` models as legacy.

### base (eip155:8453)

- **Provider**: Flipside (`BASE_FLIPSIDE`).
- **Status**: **Partial / near‑complete, aligned with BSC pattern**.
- **What exists**
  - `fact_base_events`, `fact_base_decoded_events`, `fact_base_token_transfers`, `fact_base_native_token_transfers`, `fact_base_transfers`.
  - Unified address flows and balances: `fact_base_address_credits`, `fact_base_address_debits`, `fact_base_address_balances`, plus `_by_token` variants.
- **Remaining work**
  - Similar to BSC: migrate remaining consumers off `_by_token` models onto unified `fact_base_address_*` and `fact_base_transfers`, then deprecate `_by_token` tables.

### celo (eip155:42220)

- **Provider**: Goldsky (uses `clean_goldsky_*` macros).
- **Status**: **Completed (unified EVM pattern)**.
- **What exists**
  - `fact_celo_events` (Goldsky), `fact_celo_decoded_events`, `fact_celo_token_transfers`, `fact_celo_native_token_transfers`, `fact_celo_transfers`.
  - Unified address flows and balances: `fact_celo_address_credits`, `fact_celo_address_debits`, `fact_celo_address_balances`; no `_by_token` tables.
- **Remaining work**
  - No structural unification gaps; focus is on standard testing and downstream validation.

### mantle (eip155:5000)

- **Provider**: Dune (EVM events via `clean_dune_evm_events('mantle')`).
- **Status**: **Partial**.
- **What exists**
  - `fact_mantle_events` (Dune), `fact_mantle_decoded_events`, `fact_mantle_token_transfers`.
  - Legacy `_by_token` address models: `fact_mantle_address_balances_by_token`, `fact_mantle_address_credit_by_token`, `fact_mantle_address_debit_by_token`.
- **Remaining work**
  - Add `fact_mantle_native_token_transfers` using `clean_dune_evm_native_token_transfers` (or equivalent) with the correct Coingecko ID.
  - Create unified `fact_mantle_address_credits`, `fact_mantle_address_debits`, `fact_mantle_address_balances` via `evm_address_*('mantle')`.
  - Add `fact_mantle_transfers` via `transfers('mantle', <chain_agnostic_id>)` and migrate consumers away from `_by_token` address models.

### kaia (eip155:8217)

- **Provider**: Dune (`KAIA_DUNE`, plus `clean_dune_evm_*` macros).
- **Status**: **Completed (unified EVM pattern)**.
- **What exists**
  - `fact_kaia_events` (Dune), `fact_kaia_decoded_events`, `fact_kaia_token_transfers`, `fact_kaia_native_token_transfers`, `fact_kaia_transfers`.
  - Unified address flows and balances: `fact_kaia_address_credits`, `fact_kaia_address_debits`, `fact_kaia_address_balances`; no `_by_token` tables.
- **Remaining work**
  - None at the unification‑layer level; continue with testing and model hardening as needed.

### sei (eip155:1329)

- **Provider**: Hybrid – Flipside (`SEI_FLIPSIDE`, `SEI_FLIPSIDE_CORE_EVM`) and Dune for EVM events (`clean_dune_evm_events('sei')`).
- **Status**: **Partial** (EVM and Cosmos pipelines both present).
- **What exists**
  - `fact_sei_events` (Dune EVM events), `fact_sei_decoded_events`.
  - EVM side: `fact_sei_evm_token_transfers`, `fact_sei_evm_transactions_v2`; Cosmos side has its own token transfer models.
  - Unified address flows and balances: `fact_sei_address_credits`, `fact_sei_address_debits`, `fact_sei_address_balances`, plus `_by_token` variants.
- **Remaining work**
  - Add a canonical `fact_sei_native_token_transfers` for the EVM side using the Dune native transfer macro.
  - Add `fact_sei_transfers` for the EVM pipeline via `transfers('sei', <chain_agnostic_id>)`, with clear separation from Cosmos/IBC transfers.
  - Rationalize `_by_token` vs unified address tables, ensuring consumers are aligned on the unified pattern.

### solana (solana:5eykt4usfv8p8njdtrepy1vzqkqzkvdp)

- **Provider**: Flipside (`SOLANA_FLIPSIDE`), but **non‑EVM**.
- **Status**: **N/A (Non‑EVM / custom Solana pipeline)**.
- **Notes**
  - Uses Solana‑specific sources and models (e.g., `fact_solana_token_balances`, `fact_solana_token_transfers`, forward‑filled balances under `balances/`).
  - `fact_solana_address_balances_by_token` exists, but there is no direct Solana analog of `clean_flipside_evm_events` / `transfers()`.
- **Remaining work**
  - Any unification for Solana should follow a dedicated Solana guide; current EVM‑focused refactor guide does not directly apply.

### tron (bip122:00000000000000001ebf88508a03865c)

- **Provider**: Allium + internal landing (`TRON_ALLIUM`, `PROD_LANDING`).
- **Status**: **N/A (Non‑EVM / TRON‑specific pipeline)**.
- **Notes**
  - Pipeline is based on Allium TRON raw tables and landing ingests (`raw_tron_*`), with models like `fact_tron_erc20_transfer_logs`, `fact_tron_erc20_transfer_decoded_logs`, `fact_tron_token_transfers`, and TRON‑specific address balances.
- **Remaining work**
  - EVM unification guide does not directly apply; a TRON‑specific unification pattern would need to be defined separately if desired.

### ton (tvm:-239)

- **Provider**: Internal landing (`PROD_LANDING`).
- **Status**: **N/A (Non‑EVM / TON‑specific pipeline)**.
- **What exists**
  - TON‑native models (e.g., `fact_ton_daa_txns_gas_gas_usd_revenue_revenue_native`, `fact_ton_supply_data`, `fact_ton_token_transfers`).
  - Legacy `_by_token` address models: `fact_ton_address_balances_by_token`, `fact_ton_address_credit_by_token`, `fact_ton_address_debit_by_token`.
- **Remaining work**
  - Unification under the current EVM guide is out of scope; consider a separate TON guide if you want to standardize address flows and balances across non‑EVM chains.

### sui (sui:mainnet)

- **Provider**: Internal landing + Sigma (`PROD_LANDING`, `SIGMA`).
- **Status**: **N/A (Non‑EVM / Sui‑specific pipeline)**.
- **What exists**
  - Sui‑specific models (e.g., `fact_sui_token_transfers`, `fact_sui_stablecoin_*`).
  - `fact_sui_address_balances_by_token` exists; no unified events/decoded/natives per the EVM pattern.
- **Remaining work**
  - EVM unification guide does not apply directly; Sui unification would require a separate design.

### stellar (stellar:pubnet)

- **Provider**: Internal landing (`PROD_LANDING`).
- **Status**: **N/A (Non‑EVM / Stellar‑specific pipeline)**.
- **What exists**
  - Stellar‑specific pipeline with `fact_stellar_token_transfers`, `fact_stellar_issued_supply_and_float_dbt`, and stablecoin/RWA TVL models.
  - `fact_stellar_address_balances`, `fact_stellar_address_credits`, `fact_stellar_address_debits`.
- **Remaining work**
  - No EVM unification required; consider separate guidance for standardizing non‑EVM address flows if needed.

### injective (cosmos:injective-888)

- **Provider**: Internal landing (`PROD_LANDING`).
- **Status**: **N/A (Cosmos / Injective‑specific pipeline)**.
- **What exists**
  - Injective‑specific metrics models (e.g., `fact_injective_dau_silver`, `fact_injective_fees_*`, `fact_injective_revenue_*`, `fact_injective_unlocks`).
- **Remaining work**
  - Not in scope for the EVM unification layer; a Cosmos‑oriented refactor pattern would be separate.

### near (near:mainnet)

- **Provider**: Flipside (`NEAR_FLIPSIDE`) + internal landing.
- **Status**: **N/A (Non‑EVM / NEAR‑specific pipeline)**.
- **What exists**
  - NEAR‑specific models: `fact_near_token_transfers`, `fact_near_p2p_*`, `fact_near_revenue`, `fact_near_stablecoin_*`, etc.
  - `fact_near_address_balances`, `fact_near_address_credits`, `fact_near_address_debits`.
- **Remaining work**
  - No EVM unification required; leave to a NEAR‑specific guide if you want to harmonize patterns across non‑EVM chains.

### aptos (aptos:mainnet)

- **Provider**: Flipside (`APTOS_FLIPSIDE`) + internal landing.
- **Status**: **N/A (Non‑EVM / Aptos‑specific pipeline)**.
- **What exists**
  - Aptos models for volumes, emissions, supply, and token transfers (`fact_aptos_token_transfers`, `fact_aptos_stablecoin_*`).
  - `fact_aptos_address_balances`, `fact_aptos_address_credits`, `fact_aptos_address_debits`.
- **Remaining work**
  - Outside scope of the current EVM unification guide; could be included in a separate Move‑chain standardization effort.

### ripple (xrpl:0)

- **Provider**: SonarX + internal landing (`SONARX_XRP`, `SONARX_XRP_BALANCES`, `PROD_LANDING`).
- **Status**: **N/A (XRPL‑specific pipeline)**.
- **What exists**
  - Ripple models based on SonarX sources (`transactions`, `priced_transfers`, `token_balances`) and landing supply data.
  - `fact_ripple_token_transfers`, `fact_ripple_stablecoin_*`, `fact_ripple_address_balances`.
- **Remaining work**
  - No action under the EVM unification framework; XRPL would require its own unification guide if desired.

### sonic (eip155:146)

- **Provider**: Dune (uses `clean_dune_evm_events` / `clean_dune_evm_native_token_transfers`).
- **Status**: **Partial**.
- **What exists**
  - `fact_sonic_events` (Dune), `fact_sonic_decoded_events`.
  - `fact_sonic_token_transfers`, `fact_sonic_native_token_transfers`.
  - Unified address flows and balances: `fact_sonic_address_credits`, `fact_sonic_address_debits`, `fact_sonic_address_balances`.
  - No `fact_sonic_transfers` table.
- **Remaining work**
  - Add `fact_sonic_transfers` using `transfers('sonic', <chain_agnostic_id>)` and wire it into downstream metrics.

### hyperevm (eip155:999)

- **Provider**: Goldsky (uses `clean_goldsky_*` macros).
- **Status**: **Completed (unified EVM pattern)**.
- **What exists**
  - `fact_hyperevm_events`, `fact_hyperevm_decoded_events`, `fact_hyperevm_token_transfers`, `fact_hyperevm_native_token_transfers`, `fact_hyperevm_transfers`.
  - Unified address flows and balances: `fact_hyperevm_address_credits`, `fact_hyperevm_address_debits`, `fact_hyperevm_address_balances`.
- **Remaining work**
  - None at the unification‑layer level; focus on tests and production validation.

### katana (eip155:747474)

- **Provider**: Dune (uses `clean_dune_evm_events('katana')`).
- **Status**: **Partial**.
- **What exists**
  - `fact_katana_events` (Dune), `fact_katana_decoded_events`, `fact_katana_token_transfers`.
  - Unified address flows and balances: `fact_katana_address_credits`, `fact_katana_address_debits`, `fact_katana_address_balances`.
  - No `fact_katana_native_token_transfers`, no `fact_katana_transfers`.
- **Remaining work**
  - Add `fact_katana_native_token_transfers` using the Dune native transfer macro with the correct Coingecko ID.
  - Add `fact_katana_transfers` via `transfers('katana', <chain_agnostic_id>)`.

### plasma (eip155:9745)

- **Provider**: Goldsky (uses `clean_goldsky_*` macros).
- **Status**: **Completed (unified EVM pattern)**.
- **What exists**
  - `fact_plasma_events`, `fact_plasma_decoded_events`, `fact_plasma_token_transfers`, `fact_plasma_native_token_transfers`, `fact_plasma_transfers`.
  - Unified address flows and balances: `fact_plasma_address_credits`, `fact_plasma_address_debits`, `fact_plasma_address_balances`.
- **Remaining work**
  - None at the unification‑layer level; continue with validation and monitoring.

### linea (eip155:59144)

- **Provider**: Goldsky (uses `clean_goldsky_*` macros).
- **Status**: **Partial**.
- **What exists**
  - `fact_linea_events`, `fact_linea_decoded_events`, `fact_linea_token_transfers`, `fact_linea_traces`.
  - Unified address flows and balances: `fact_linea_address_credits`, `fact_linea_address_debits`, `fact_linea_address_balances`.
  - No `fact_linea_native_token_transfers`, no `fact_linea_transfers`.
- **Remaining work**
  - Add `fact_linea_native_token_transfers` via `clean_goldsky_evm_native_token_transfers('linea', <coingecko_id>)`.
  - Add `fact_linea_transfers` with `transfers('linea', <chain_agnostic_id>)` and migrate downstream metrics to consume it.

---

## Summary of Chains Requiring Further EVM Unification Work

- **Flipside EVM chains with remaining work**
  - **ethereum**: missing `fact_ethereum_transfers`; `_by_token` still present.
  - **arbitrum**: missing native token transfers, unified address `credits/debits/balances`, and transfers union.
  - **optimism**: legacy `native_transfers` model; missing canonical `*_native_token_transfers`, unified address `credits/debits/balances`, and transfers union.
  - **polygon**: missing native token transfers, unified address `credits/debits/balances`, and transfers union.
  - **avalanche**: missing native token transfers and transfers union.
  - **bsc** and **base**: unified models exist; remaining work is primarily deprecating `_by_token` models and ensuring all consumers use the unified pipeline.

- **Dune / Goldsky EVM chains with remaining work**
  - **mantle (Dune)**: missing native token transfers, unified address `credits/debits/balances`, and transfers union.
  - **sei (hybrid Flipside/Dune)**: needs unified EVM native token transfers and transfers union for the EVM side; `_by_token` cleanup.
  - **sonic (Dune)**: needs `fact_sonic_transfers`.
  - **katana (Dune)**: needs native token transfers and transfers union.
  - **linea (Goldsky)**: needs native token transfers and transfers union.

- **Goldsky / Dune EVM chains already aligned with the unified pattern**
  - **celo**, **kaia**, **hyperevm**, **plasma**: all key unified models exist; no structural gaps per the current guide.

- **Non‑EVM or custom chains (Solana, Tron, TON, Sui, Stellar, Injective, NEAR, Aptos, Ripple)**
  - Currently use bespoke pipelines; the Flipside/Dune/Goldsky EVM unification checklist does not directly apply.
  - If desired, future work would involve drafting chain‑specific unification guides rather than reusing the EVM template.


