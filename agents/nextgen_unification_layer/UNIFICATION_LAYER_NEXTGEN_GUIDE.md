## Next‑Generation Unification Layer Design (Cross‑VM)

### 1. Purpose & Motivation

- **Goal**: Define what a *truly unified* data layer looks like across:
  - **Providers**: Flipside, Dune, Goldsky, Snowpipe, Goku, etc.
  - **VMs**: EVM, Hypercore / Hyperliquid, Solana, Cosmos, Aptos, etc.
- **Why now**:
  - The current “standardized” macros (`decode_artemis_events`, `token_transfer_events`, `evm_address_*`, `transfers`, etc.) are **standardized for EVM chains only**.
  - Hypercore / Hyperliquid work exposed that non‑EVM chains cannot plug into these macros without encoding their data as EVM logs and expanding events.
- **This document**:
  - Captures **what we have today** (EVM unification).
  - Articulates a **cross‑VM target design** using Raw, Bronze, Silver, Gold constructs.
  - Uses **Hypercore / Hyperliquid** as a first non‑EVM case study.

Reference docs:

- EVM‑only flow: `agents/EVM_UNIFICATION_LAYER_REFACTOR_GUIDE.md`
- Hypercore / Hyperliquid flow: `agents/HYPERCORE_UNIFICATION_LAYER_GUIDE.md`
- Hyperliquid lineage: `agents/HYPERLIQUID_DATA_FLOW_GUIDE.md`

---

## 2. What We Have Today (EVM Unification)

### 2.1 EVM event and decoding stack

For EVM chains the standardized flow is:

- `fact_<chain>_events`
  - Provider‑specific macros (e.g. `clean_flipside_evm_events`, `clean_dune_evm_events`, `clean_goldsky_evm_events`) normalize raw provider logs into a common EVM event schema:
    - `block_number`, `block_timestamp`, `transaction_hash`, `transaction_index`, `event_index`,
    - `contract_address`, `topic_zero`, `topics`, `data`, `topic_data`.
- `fact_<chain>_decoded_events` via `decode_artemis_events('<chain>')`:

```1:43:macros/standardization/decode_artemis_events.sql
{% macro decode_artemis_events(chain, realtime=False) %}
    with
    events as (
        select
            block_number
            , block_timestamp
            , transaction_hash
            , transaction_index
            , event_index
            , contract_address
            , topic_data
            , topic_zero
            , topics
            , data
            , array_size(topics) - 1 as indexed_topic_count
        from {{ ref("fact_" ~ chain ~ "_events") }}
        ...
    )
    select
        ...
        , b.event_name
        , pc_dbt_db.prod.decode_evm_event_log_v5(event_info, data, topics) AS decoded_log_with_status
        , decoded_log_with_status[0] as decoded_log
        , decoded_log_with_status[1]::boolean as decoded_log_status
        , b.topic_zero
        , b.event_info
    from events a
    inner join {{ ref("dim_events_silver") }} b
        on a.topic_zero = b.topic_zero and a.indexed_topic_count = b.indexed_topic_count
{% endmacro %}
```

Key properties:

- **EVM‑specific semantics**:
  - Requires `topic_zero`, `topics`, `data` and computes `indexed_topic_count`.
  - Uses `pc_dbt_db.prod.decode_evm_event_log_v5` which is explicitly an **EVM log decoder**.
- **Global EVM event dimension**:
  - `dim_events_silver` (from `models/dimensions/events/dim_events_silver.sql`) is built from `dim_contract_abis` + `DECODING.dim_all_abis`.
  - It maps ABI JSON → `topic_zero` + `indexed_topic_count`, giving a canonical mapping for **EVM events across all EVM chains**.

This is a **good pattern** (one global dimension, per‑chain fact tables), but it is **entirely EVM‑centric**.

### 2.2 EVM token transfers and balances

- `fact_<chain>_token_transfers` via `token_transfer_events('<chain>')`:

```1:30:macros/standardization/token_transfer_events.sql
{% macro token_transfer_events(chain, realtime=False) %}
with
    prices as ({{get_multiple_coingecko_price_with_latest(chain)}})
    , contract_addresses as (...)
    , token_transfers as (
        select
            block_timestamp,
            block_number,
            transaction_hash,
            transaction_index,
            event_index,
            contract_address,
            decoded_log:"from"::string as from_address,
            decoded_log:"to"::string as to_address,
            try_to_number(decoded_log:"value"::string) as amount_raw
        from {{ ref("fact_" ~ chain ~ "_decoded_events") }}
        where topic_zero = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
          and data != '0x'
          and amount_raw is not null
        ...
    )
select
    ...
    , amount_raw / pow(10, contract_addresses.decimals) as amount_native
    , amount_native * prices.price as amount
    , prices.price
from token_transfers
left join prices ...
{% endmacro %}
```

Properties:

- Hard‑coded to **ERC20 `Transfer`** (`topic_zero` filter).
- Expects `decoded_log` with `"from"`, `"to"`, `"value"` – output of `decode_artemis_events`.
- Assumes EVM‑style `contract_address` and Coingecko pricing keyed by that address.

- Address flows/balances:
  - `evm_address_credits`, `evm_address_debits`, `evm_address_balances`, `transfers` macros all assume:
    - EVM `value_precise_raw` semantics,
    - EVM blocks/transactions ordering,
    - EVM‑style contract addresses and chain IDs.

**Conclusion**: we have a solid **EVM unification layer**, but every major macro is bound to EVM conventions. Non‑EVM chains cannot plug into this without pretending to be EVM.

---

## 3. Target State: Raw → Bronze → Silver → Gold

Our operating premise is that *most blockchains can be described with the same conceptual fact tables (events, transactions, traces, flows) plus a handful of global dimensions*. The unification layer is the **Silver tier** in that stack; everything upstream exists to deliver standardized tables into Silver, and everything downstream assumes Silver is the canonical contract.

### 3.1 Raw Layer (Landing)
- **Purpose:** ingest without mutation.
- **Sources:** Snowflake Landing DB schemas, external provider views, JSON/Parquet wrappers from data lake teams.
- **Rules:**
  - No transformation beyond lightweight wrappers (flatten JSON, expose columns, enforce data types).
  - References to external warehouses (e.g., Snowpipe, Flipside) live here as foreign views to avoid duplicating data.
  - Serves as the audit trail for what arrived from providers.

### 3.2 Bronze Layer (Provider- & Chain-Specific Wrangling)
- **Purpose:** encode all provider nuance, domain-specific wrangling, and historical fixes.
- **Characteristics:**
  - Chain-specific schemas (e.g., `bronze_hyperliquid`, `bronze_base`).
  - Incremental models that stitch together multiple raw feeds (e.g., `fact_hyperliquid_trades_hyperliquid_public.sql` unions Snowpipe, landing, block feeds and stashes pre/post cutover windows).
  - Fixed-history unioning (e.g., Hyperliquid’s pre‑2025‑08‑25 data) happens here.
  - Bronze owns all the “weird” logic: decoding bespoke payloads, parsing `side_info`, reconciling multiple providers, applying heuristics.
- **Output:** Bronze emits chain-local, high-granularity tables ready to be reshaped into the standard Silver schema.

### 3.3 Silver Layer (The Unification Layer)
- **Purpose:** house the VM-agnostic fact tables that downstream macros consume.
- **Contracts:** the canonical tables we’ve already defined—`fact_<chain>_events`, `fact_<chain>_decoded_events`, `fact_<chain>_token_transfers`, `fact_<chain>_native_token_transfers`, `fact_<chain>_transfers`, `fact_<chain>_address_*`, plus any standardized transaction/trace tables.
- **Rules:**
  - Schemas are aligned across chains (same column names/types). Chains are separated by schema or `chain`/`vm_type` columns, not by bespoke table layouts.
  - Global macros (stablecoin metrics, address balances, etc.) run **only** on Silver tables.
  - Silver tables reference the **Dimension Hub** (below) for assets, addresses, events, applications.
  - All chain/provider nuance has already been handled in Bronze; Silver SQL should be boring: selects, unions, column renames.
- **Example:** `models/staging/hyperliquid_unified/fact_hyperliquid_events.sql` is the Hypercore implementation of `fact_<chain>_events`.

### 3.4 Gold Layer (Standard Outputs)
- **Purpose:** receive the outputs of the global macros operating on Silver (e.g., stablecoin dashboards, P&L aggregates, address activity metrics).
- **Rules:**
  - Still organized by chain schema, but every chain runs the exact same macro set so the Gold schema mirrors across chains.
  - No chain-specific transformations here; Gold is purely “Silver + shared macros”.

### 3.5 Output / Metrics Layer
- **Purpose:** optional final landing zone for materialized artifacts (dashboards, API extracts, CSV exports).
- **Notes:** Gold and Output/Metrics can be physically separate dbs or combined, but conceptually Gold = standardized core metrics, Output/Metrics = any downstream formatting for products/reporting.

### 3.6 Dimension Hub
A global schema housing shared dimensions. Every Silver table references these dimensions; Bronze populates them.

- `dim_addresses_global`: consolidates all addresses/accounts, with attributes like `chain`, `vm_type`, provider-specific metadata, compliance tags, etc.
- `dim_events_global`: extends `dim_events_silver` into a cross-VM catalog (see §3.7).
- `dim_assets_global`: canonical asset IDs that map provider symbols/contract addresses to standardized names, categories, linked applications.
- `dim_applications_global`: cross-chain app registry (protocol names, categories, canonical IDs).
- All dimensions are Type 2 SCDs so historical attributes are preserved.

> **Open Question:** Some applications require bespoke reporting (e.g., a specific DEX or bridge). The pattern we should follow is: build the app-specific wrangling in Bronze (within the chain schema), feed the standardized portions into Silver/Gold, and keep any truly bespoke reporting views alongside Gold but clearly labeled as application-specific. That way the core unification layer stays clean while still allowing deep dives where necessary.

### 3.7 Global Event Dimension (`dim_events_global`)
- The Dimension Hub houses `dim_events_global`, a superset of today’s `dim_events_silver`.
- Columns: `event_id`, `vm_type`, `chain`, `provider`, `event_family`, `event_name`, `event_schema`, plus VM-specific keys (EVM: `topic_zero`, `indexed_topic_count`; Hypercore: market/event identifiers; Solana: program+variant; etc.).
- Population strategy:
  - Bronze-derived processes insert/update rows whenever new event families are encountered.
  - Silver fact tables reference `event_id` (or `event_family` + key) instead of re-encoding VM-specific metadata.

### 3.8 VM-Agnostic Fact Contracts (Silver)
For each chain we implement the same set of Silver tables, regardless of VM:

1. `fact_<chain>_events` – block/timestamp/tx/address + VM-agnostic payload; references `dim_events_global`.
2. `fact_<chain>_decoded_events` – view/table that attaches normalized decoded payloads for families that need them.
3. `fact_<chain>_token_transfers`, `fact_<chain>_native_token_transfers`, `fact_<chain>_transfers`.
4. `fact_<chain>_address_credits`, `fact_<chain>_address_debits`, `fact_<chain>_address_balances`.
5. Optional: `fact_<chain>_transactions`, `fact_<chain>_traces`, `fact_<chain>_blocks` views to satisfy the “8+3” expectation.

VM-specific implementations live in Bronze; Silver simply applies the shared schema.


## 4. Cross‑VM Token & Native Transfers

### 4.1 VM‑agnostic transfer contract

Define a common shape independent of EVM:

- `chain`, `vm_type`.
- `block_timestamp`, `block_number`.
- `tx_hash`.
- `from_address`, `to_address`.
- `asset_id` (chain‑agnostic token identifier; can be a `(chain, contract_address)` pair for EVM, or Hypercore token id).
- `amount_native` (quantity in token units).
- Optional:
  - `direction` / `trade_type` / `side` for trading‑driven flows.
  - `fee_amount_native`, `fee_asset_id`.

Then define:

- `fact_<chain>_token_transfers` – non‑native token flows.
- `fact_<chain>_native_token_transfers` – native asset flows (gas, base currency).
- `fact_<chain>_transfers` – union.

### 4.2 VM‑specific implementations

- **EVM**:
  - `token_transfer_events('<chain>')` is the EVM implementation of `standard_token_transfers(chain, vm_type='evm')`:
    - Pulls ERC20 `Transfer` events from `fact_<chain>_decoded_events`.
    - Uses EVM `contract_address` + Coingecko pricing to derive `amount_native`, `amount`.
  - Native transfers via `clean_*_native_token_transfers` macros.

- **Hypercore / Hyperliquid**:
  - `fact_hyperliquid_token_transfers` in `hyperliquid_unified` already:
    - Reads from `fact_hyperliquid_decoded_events` (trade events).
    - Emits EVM‑like columns: `block_timestamp`, `block_number`, `tx_hash`, `from_address`, `to_address (null)`, `contract_address`/`symbol`, `transfer_volume`.
  - This is the **Hypercore implementation** of the token‑transfer contract, even though it is synthetic and not derived from ERC20 logs.

Key point: **downstream macros care about the contract, not the VM**. As long as `fact_<chain>_token_transfers` exposes the right columns and semantics, stablecoin metrics and address balances can operate without knowing whether the underlying VM is EVM or Hypercore.

---

## 5. Address Flows and Balances

### 5.1 VM‑agnostic flows

Given `fact_<chain>_transfers` (union of token + native transfers), define:

- `fact_<chain>_address_credits` – inflows per `(chain, vm_type, address, asset_id, block_timestamp)`.
- `fact_<chain>_address_debits` – outflows with the same contract.
- `fact_<chain>_address_balances` – windowed net balances over time.

For EVM:

- Current `evm_address_credits`, `evm_address_debits`, `evm_address_balances` macros implement this for `vm_type='evm'` using EVM‑specific assumptions.

For Hypercore:

- `fact_hyperliquid_address_balances` in `hyperliquid_unified` is currently:
  - Built directly from `PC_DBT_DB.fact_hyperliquid_perp_balances` + `fact_hyperliquid_spot_balances`.
  - Already shaped like `fact_<chain>_address_balances` (with `block_timestamp`, `block_number=null`, `contract_address`, `address`, `balance_native`, `segment`, `address_prefix`).
- Longer‑term:
  - Introduce a generic `standard_address_balances(chain, vm_type)` macro that:
    - For EVM → dispatches to `evm_address_balances`.
    - For Hypercore → uses balances or flows as appropriate.

---

## 6. Hypercore / Hyperliquid as First Non‑EVM Case Study

Hypercore work has already followed this philosophy:

- `models/staging/hyperliquid_unified/fact_hyperliquid_events.sql`
  - Built directly from `PC_DBT_DB.PROD.FACT_HYPERLIQUID_NODE_FILLS_HOURLY`.
  - Conforms to the **events contract** (block/time/tx_hash/address/payload).
- `fact_hyperliquid_decoded_events.sql`
  - Thin wrapper over events (no EVM decoding).
- `fact_hyperliquid_token_transfers.sql`
  - Synthetic transfers from decoded events, using `HYPERLIQUID_INFO.tokens` for `contract_address` & `symbol`.
- `fact_hyperliquid_address_balances.sql`
  - Unified perp + spot balances into an EVM‑style address balances table.

The Hypercore guide (`agents/HYPERCORE_UNIFICATION_LAYER_GUIDE.md`) describes these as the **non‑EVM implementation** of the same 8+3 table contract used for EVM chains.

---

## 7. Next Steps Toward a Real Unification Layer

1. **Make EVM nature explicit in macro names or docs**
   - Option A: Rename to `evm_decode_artemis_events`, `evm_token_transfer_events`, `evm_address_balances`, etc.
   - Option B: Keep names but document clearly (as we have started doing) that they are EVM‑only implementations of a conceptual interface.

2. **Introduce VM‑aware dispatch macros**
   - `standard_decode_events(chain, vm_type)` → calls EVM or Hypercore decoders.
   - `standard_token_transfers(chain, vm_type)` → EVM or Hypercore implementation.
   - `standard_address_balances(chain, vm_type)` → EVM or Hypercore implementation.

3. **Design `dim_events_global`**
   - Start with EVM (`dim_events_silver` + `dim_contract_abis`) and add Hypercore/other VM event catalogs.
   - Gradually migrate decoders to reference `dim_events_global` instead of VM‑specific dimensions.

4. **Refactor stablecoin & metrics macros**
   - Ensure they depend only on:
     - `fact_<chain>_token_transfers` / `fact_<chain>_stablecoin_transfers`.
     - `fact_<chain>_address_balances` / `fact_<chain>_stablecoin_balances`.
   - Remove any accidental assumptions that those inputs are EVM‑only.

This document should be treated as the **design north star** for cross‑VM unification.  
The EVM and Hypercore guides remain the concrete, VM‑specific playbooks until we have the generic `standard_*` interfaces in place.

---

## 8. Operational Playbook: Onboarding a New Chain

Grounded in the “light macro layer” idea above, onboarding a new chain (EVM or non-EVM) should follow these steps:

1. **Wrangle raw data into the unified schema early**
   - Build `fact_<chain>_events` directly on the provider sources, molding the columns to the VM-agnostic contract (block/timestamp/tx/event_index/address/payload).
   - Do any heavy parsing/normalization here so downstream macros can stay simple.

2. **Register event types in `dim_events_global`**
   - For each event family you want downstream, insert one record describing:
     - `vm_type`, `chain`, `provider`, `event_family`, `event_name`, `event_schema`.
     - VM-specific keys (`topic_zero` & `indexed_topic_count` for EVM; market id or message type for Hypercore, etc.).
   - Even if a chain only has one event type today, the upfront work is just adding that single record. Future event expansions become a data-entry exercise.

3. **Implement `fact_<chain>_decoded_events` via the VM-aware decoder**
   - Call the appropriate macro (`decode_artemis_events` for EVM, Hypercore decoder, etc.) so the decoded table adheres to the same contract (`event_id`, `decoded_payload`, normalized columns).

4. **Emit transfers through the standard contract**
   - Build `fact_<chain>_token_transfers`, `fact_<chain>_native_token_transfers`, and `fact_<chain>_transfers` by calling the VM-aware macro or implementation.
   - Ensure outputs use chain-agnostic asset identifiers and include `vm_type`.

5. **Wire address flows/balances + stablecoin macros**
   - Use the shared macros (`standard_address_balances`, `stablecoin_metrics_*`, etc.) once the transfer contract is satisfied.
   - This keeps downstream work “low-code,” because the macros will reference only the unified tables.

6. **Document + test**
   - Update the chain’s guide (EVM, Hypercore, or future VM-specific one) with any nuances.
   - Add lightweight tests (unique keys, not-null checks) so future macro improvements can trust the contracts.

Following this playbook keeps the “system” light: most of the effort happens once—when a chain’s raw data is wrangled into the unified schema and its events are registered in `dim_events_global`. After that, expanding features is largely a matter of adding rows to the dimension tables or enhancing global macros, not rewriting per-chain SQL.


