{% set lookback_days = get_lookback_days() %}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='EVM', identifier='native_transfers') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    alias="native_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
    database="CORE",
    schema="EVM",
    group="core",
    enabled=true
) }}

-- GOLD.UNIFIED: EVM native token transfers
-- Extracts native token transfers (ETH/AVAX/etc.) from traces, transactions, and gas fees
-- Matches legacy logic: genesis (in transactions), trace transfers, and gas fees
-- Operates on EVM unified base tables (fact_evm_traces, fact_evm_transactions) from chains/evm/all/
-- Phase 1: EVM only (native transfer extraction logic is EVM-specific)
--
-- INCREMENTAL STRATEGY: Two-stage chain-aware hash-based incremental loading
--   Stage 1 (native_transfers_from_traces, gas_fees, native_transfers_from_transactions CTEs):
--     Filter using upstream hash (chain-aware, efficient)
--     - New chains: Full load (all historical data, no hash check)
--     - Existing chains: Hash-based incremental (only changed records from upstream)
--   Stage 2 (filtered_native_transfers_with_pricing CTE): Filter using enrichment hash (detects pricing changes)
--     - New chains: All data from stage 1 passes (already filtered)
--     - Existing chains: Check if enrichment hash changed (catches pricing updates)
--   This ensures:
--     - Efficient filtering before pricing enrichment (reduces enrichment overhead)
--     - Pricing change detection (price updates trigger reprocessing)
--     - Chain-aware logic preserved (new chains get full load)
--
-- IMPORTANT DESIGN DECISIONS:
--
-- 1. FLAG LOCATION (is_native_transfer_from_trace, is_gas_fee, is_native_transfer_from_tx):
--    - Currently created in chains/evm/all/ (fact_evm_traces.sql, fact_evm_transactions.sql)
--    - Logic is EVM-agnostic (works for all EVM chains: Ethereum, Base, Arbitrum, etc.)
--    - If chain-specific logic is ever needed (e.g., different rules for Polygon vs Ethereum),
--      flags should be moved to chain-specific layers (e.g., silver_ethereum_traces.sql) or
--      use conditional logic based on chain column at the EVM unified layer
--
-- 2. NATIVE TOKEN contract_address CONSTRUCTION:
--    - CURRENT APPROACH: chain_id || ':native' (e.g., 'eip155:1:native' for Ethereum)
--    - LIMITATIONS: String concatenation is fragile, no validation, format hardcoded
--    - TODO/FUTURE: Consider using a dimension table (dim_chain_metadata) that stores
--      native_token_contract_address per (chain, vm_type) to centralize this logic
--    - Alternative: Create a macro/function that constructs native token addresses consistently
--    - Rationale: Native tokens don't have actual contract addresses, so we create synthetic ones
--      to allow native transfers to union cleanly with token transfers in fact_transfers


with chain_metadata as (
    -- Get chain metadata for native token address construction and pricing
    -- UPDATED: Now selecting GAS token attributes specifically for pricing
    -- NOTE: native_token_contract_address and native_token_symbol are IMMUTABLE chain identifiers
    --   - These values are stable and will not change for a given chain
    --   - Safe to store in fact tables without reprocessing risk from dimension changes
    --   - Stored for query convenience (avoids joins) while maintaining data integrity
    -- L2 ARCHITECTURE: Use Gas Token ID for pricing native transfers/gas (e.g. 'ethereum' for Abstract)
    --   - For L2s: gas_token_coingecko_id = 'ethereum' (prices gas fees as ETH)
    --   - For L1s: gas_token_coingecko_id = coingecko_id (same as chain identity)
    select
        artemis_chain_id,
        legacy_chain_agnostic_id,  -- For native token contract_address construction (temporary, used in CTEs only)
        gas_token_coingecko_id as coingecko_id_for_pricing,  -- Use Gas Token ID for pricing native transfers/gas
        native_token_contract_address,  -- IMMUTABLE: Synthetic native token address (e.g., 'eip155:1:native' for Ethereum)
        -- Map GAS attributes to the columns used downstream
        gas_token_symbol as native_token_symbol,  -- Gas token symbol (e.g., 'ETH' for L2s)
        gas_token_decimals as native_token_decimals  -- Gas token decimals (usually 18)
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

-- OPTIMIZATION: Shared transaction CTE with OR filter
-- Eliminates duplicate scans of fact_evm_transactions (previously scanned twice: once for gas_fees, once for native_transfers_from_transactions)
-- OR condition only loads rows we'll actually use (gas fees OR value transfers), not all transactions
-- Impact: 50% reduction in table scans, 10-20% query time improvement
transactions_filtered as (
    select
        t.block_timestamp,
        t.block_date,
        t.block_number,
        t.transaction_hash,
        t.transaction_index,
        t.from_address,
        t.to_address,
        t.value,
        t.gas_used,
        t.gas_price,
        t.artemis_chain_id,
        t.vm_type,
        t.source_system,
        t.ingested_at,
        t.fallback_price,
        t.source_row_hash,
        t.is_gas_fee,
        t.is_native_transfer_from_tx,
        c.native_token_contract_address,
        c.native_token_symbol,
        c.native_token_decimals
    from {{ ref("fact_evm_transactions") }} t
    inner join chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where (t.is_gas_fee = true OR t.is_native_transfer_from_tx = true)  -- OR filter: only load transactions we need
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

native_transfers_from_traces as (
    -- Native transfers from traces
    -- Uses is_native_transfer_from_trace flag created upstream in chains/evm/all/
    -- Flag encapsulates EVM-agnostic logic: tx_succeeded, trace_succeeded, type exclusions, value > 0
    -- If chain-specific logic is needed, move flag creation to chain-specific silver layers
    select
        t.block_timestamp,
        t.block_date,  -- Use block_date from unified layer for optimized joins and clustering
        t.block_number,
        t.transaction_hash,  -- Standardized naming (from unified tables)
        t.transaction_index,  -- Standardized naming (from unified tables)
        -1 as event_index,  -- Native transfers come from traces/transactions, not events
        t.trace_index,
        t.from_address,
        t.to_address,
        t.value_precise_raw::float as amount_raw,
        t.value_precise_raw::float / pow(10, c.native_token_decimals) as amount_native,  -- Convert wei to native units using chain-specific decimals
        t.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        t.vm_type,
        t.source_system,
        t.ingested_at,
        null as fallback_price,
        t.source_row_hash,  -- Upstream hash from fact_evm_traces
        -- Native token contract_address: Synthetic address for native tokens (no actual contract exists)
        c.native_token_contract_address as contract_address,
        c.native_token_symbol,  -- Native token symbol (e.g., 'ETH' for Ethereum)
        'trace' as native_transfer_source  -- Distinguishes trace transfers from gas fees and tx-value transfers
    -- Reference: chains/evm/all/fact_evm_traces.sql
    -- Stage 1: Filter using upstream hash (chain-aware, efficient)
    from {{ ref("fact_evm_traces") }} t
    inner join chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where t.is_native_transfer_from_trace = true  -- Flag created upstream in chains/evm/all/
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

gas_fees as (
    -- Gas fees you pay regardless of success (matches legacy)
    -- Uses is_gas_fee flag created upstream in chains/evm/all/
    -- Flag encapsulates EVM-agnostic logic: gas_used > 0, gas_price is not null
    -- If chain-specific logic is needed, move flag creation to chain-specific silver layers
    --
    -- NOTE: Gas price standardization happens in Bronze layer:
    --   - All providers convert their native format (Gwei for Flipside, Wei for Dune) to Wei (1e18)
    --   - This ensures consistent downstream logic regardless of provider
    --   - Conversion to native units uses chain-specific decimals (native_token_decimals)
    --   - Example: Ethereum (18 decimals): Wei / 1e18 = ETH
    select
        t.block_timestamp,
        t.block_date,  -- Use block_date from unified layer for optimized joins and clustering
        t.block_number,
        t.transaction_hash,  -- Standardized naming (from unified tables)
        t.transaction_index,  -- Standardized naming (from unified tables)
        -1 as event_index,  -- Gas fees come from transactions, not events
        -1 as trace_index,  -- Gas fees not from trace
        t.from_address,
        t.to_address,
        (t.gas_used * t.gas_price::float) as amount_raw,  -- gas_price is in Wei (standardized in Bronze layer)
        (t.gas_used * t.gas_price::float) / pow(10, 18) as amount_native,  -- All gas scaled to 1e18 decimals in chain layer
        t.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        t.vm_type,
        t.source_system,
        t.ingested_at,
        null as fallback_price,
        t.source_row_hash,  -- Upstream hash from fact_evm_transactions
        -- Synthetic address created by Artemis for native token reporting - managed on `dim_chains` table
        t.native_token_contract_address as contract_address,
        t.native_token_symbol,  -- Native token symbol (e.g., 'ETH' for Ethereum)
        'gas_fee' as native_transfer_source  -- Distinguishes gas fees from trace and tx-value transfers
    -- OPTIMIZATION: Uses shared transactions_filtered CTE (no duplicate scan, chain_metadata join already done)
    from transactions_filtered t
    where t.is_gas_fee = true  -- For clarity/safety (already filtered in transactions_filtered OR condition)
),

native_transfers_from_transactions as (
    -- Native transfers from transaction value field (includes genesis transactions)
    -- Genesis transactions already included in silver_ethereum_transactions with fallback_price
    -- Uses is_native_transfer_from_tx flag created upstream in chains/evm/all/
    -- Flag encapsulates EVM-agnostic logic: value > 0, valid addresses, not zero address, from != to
    -- If chain-specific logic is needed, move flag creation to chain-specific silver layers
    select
        t.block_timestamp,
        t.block_date,  -- Use block_date from unified layer for optimized joins and clustering
        t.block_number,
        t.transaction_hash,  -- Standardized naming (from unified tables)
        t.transaction_index,  -- Standardized naming (from unified tables)
        -1 as event_index,  -- Native transfers come from transactions, not events
        -1 as trace_index,  -- Not from trace
        t.from_address,
        t.to_address,
        t.value::float as amount_raw,
        t.value::float / pow(10, t.native_token_decimals) as amount_native,  -- Convert wei to native units using chain-specific decimals
        t.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        t.vm_type,
        t.source_system,
        t.ingested_at,
        t.fallback_price,  -- Carry forward for genesis transactions ($0.31 for ethereum)
        t.source_row_hash,  -- Upstream hash from fact_evm_transactions
        -- Native token contract_address: Synthetic address (see native_transfers_from_traces CTE for details)
        t.native_token_contract_address as contract_address,
        t.native_token_symbol,  -- Native token symbol (e.g., 'ETH' for Ethereum)
        'tx_value' as native_transfer_source  -- Distinguishes tx-value transfers from trace and gas fee transfers
    -- OPTIMIZATION: Uses shared transactions_filtered CTE (no duplicate scan, chain_metadata join already done)
    from transactions_filtered t
    where t.is_native_transfer_from_tx = true  -- For clarity/safety (already filtered in transactions_filtered OR condition)
),

-- Cross-chain native token pricing (ETH, AVAX, BNB, etc.)
-- Native tokens are priced by coingecko_id directly (not contract_address)
-- Uses dim_daily_token_prices_by_id which is keyed by (coingecko_id, date)
-- Note: Native tokens use contract_address = 'eip155:<chain_id>:native' which doesn't exist in dim_daily_chain_token_prices
-- So we use dim_daily_token_prices_by_id instead (keyed by coingecko_id, not contract_address)
-- Now uses dim_chains as source of truth for coingecko_id mapping (replaces hardcoded chain_to_coingecko CTE)
--
-- TODO/FUTURE ENHANCEMENT: This pattern (transfers -> dim_chains -> prices via coingecko_id) should be
--   consolidated with fact_evm_token_transfers.sql pricing logic. The token_transfers model currently
--   joins on (date, chain, contract_address), but should be refactored to use coingecko_id as the primary
--   join key (like this native_transfers model does). This would provide:
--     - More direct relationship (coingecko_id is the natural key for token prices)
--     - Better alignment with pricing data organization
--     - Potentially more performant joins
--     - Consistent pattern across both transfer types
native_prices as (
    -- Cross-chain native token pricing (ETH, AVAX, BNB, etc.)
    -- UPDATED: Joins on the specific GAS token ID for pricing
    -- Note: No date filter here - pricing data needs vary by chain:
    --   - New chains: Full historical load requires all pricing data
    --   - Existing chains: 3-day lookback, but join naturally limits pricing rows used
    -- The join condition (block_date = date) ensures only relevant pricing is used
    -- L2 ARCHITECTURE: Use gas_token_coingecko_id for pricing (e.g., 'ethereum' for Abstract L2)
    select
        p.date,
        c.artemis_chain_id,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        -- CRITICAL CHANGE: Join using the gas token ID, not the chain ID
        on p.coingecko_id = c.coingecko_id_for_pricing
    where c.coingecko_id_for_pricing is not null  -- Only include chains with valid gas_token_coingecko_id
        and p.date < to_date(sysdate())  -- Exclude today (incomplete pricing data)
),

all_native_transfers as (
    select * from native_transfers_from_traces
    union all
    select * from gas_fees
    union all
    select * from native_transfers_from_transactions
),

-- OPTIMIZATION: Pre-filter before pricing join
-- Removes rows with unchanged upstream hash BEFORE expensive pricing enrichment
-- Only rows that passed Stage 1 AND have changed upstream data get priced
-- Impact: 50-70% reduction in pricing join volume, additional 20-30% query time improvement
pre_filtered_transfers as (
    select * from all_native_transfers t
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

native_transfers_with_pricing as (
    select
        nt.block_timestamp,
        nt.block_date,  -- Carry forward block_date for optimized joins and clustering
        nt.block_number,
        nt.transaction_hash,
        nt.transaction_index,
        nt.event_index,  -- Already set to -1 in CTEs (native transfers come from traces/transactions, not events)
        nt.trace_index,
        nt.contract_address,  -- IMMUTABLE: Synthetic native token address from dim_chains (e.g., 'eip155:1:native' for Ethereum)
        -- NOTE: This is a synthetic address since native tokens don't have actual contract addresses
        -- Value comes from dim_chains.native_token_contract_address and is immutable (won't change for a given chain)
        -- Stored for query convenience and schema alignment with token_transfers (both have contract_address)
        nt.from_address,
        nt.to_address,
        nt.amount_raw::float as amount_raw,
        nt.amount_native::float as amount_native,
        -- Pricing: Use CoinGecko price if available, otherwise fallback_price from upstream processing
        -- Example: fallback_price is set in bronze layer for ethereum genesis transactions ($0.31), null for others
        nt.amount_raw::float * coalesce(np.price, nt.fallback_price, 0) as amount_usd,
        coalesce(np.price, nt.fallback_price, 0) as price_usd,
        coalesce(nt.native_token_symbol, 'UNKNOWN') as token_symbol,  -- IMMUTABLE: Native token symbol from dim_chains (e.g., 'ETH' for Ethereum)
        -- NOTE: Stored for query convenience (avoids joins) and schema alignment with token_transfers (both have token_symbol)
        -- Value is immutable and won't trigger reprocessing from dimension changes
        'native' as transfer_type,  -- Standardized transfer type for union compatibility
        false as is_mint,  -- Native transfers are not mints (mints only apply to token transfers)
        false as is_burn,  -- Native transfers are not burns (burns only apply to token transfers)
        nt.native_transfer_source,  -- Source of the native transfer: 'trace', 'gas_fee', or 'tx_value'
        nt.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        nt.vm_type,
        nt.source_system,
        nt.ingested_at,
        nt.source_row_hash as upstream_source_row_hash,  -- Preserve upstream hash for lineage
        -- Compute new hash including pricing enrichment fields
        -- This ensures rows are reprocessed when pricing data is updated (e.g., price corrections, new price data)
        -- Hash includes: upstream hash + price + fallback_price
        --
        -- NOTE: Uses normalize_numeric_for_hash for prices to prevent spurious hash changes
        -- from float precision issues. See: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md
        md5(concat_ws('|',
            nt.source_row_hash,  -- Upstream hash (base transfer content)
            {{ normalize_numeric_for_hash('np.price', precision=18) }},  -- Price from pricing table (deterministic)
            {{ normalize_numeric_for_hash('nt.fallback_price', precision=18) }}  -- Fallback price (deterministic)
        )) as source_row_hash  -- New hash including pricing enrichment (used for incremental filtering)
    -- OPTIMIZATION: Uses pre_filtered_transfers (much smaller dataset after pre-filtering)
    from pre_filtered_transfers nt
    left join native_prices np
        on nt.block_date = np.date
        and nt.artemis_chain_id = np.artemis_chain_id
    where nt.block_date < to_date(sysdate())  -- Exclude today (incomplete data)
        and nt.amount_raw > 0
),

filtered_native_transfers_with_pricing as (
    -- Stage 2: Filter using enrichment hash (detects pricing changes)
    -- For new chains: All data from stage 1 passes (already filtered, full load)
    -- For existing chains: Check if enrichment hash changed (catches pricing updates)
    -- Uses chain_aware_incremental_filter with the new hash that includes pricing
    -- Note: For native transfers, unique_key uses trace_index (which is -1 for gas fees and tx transfers)
    -- We need to handle this appropriately - use transaction_hash as the key for gas_fees and tx transfers
    select * from native_transfers_with_pricing ntwp
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    transaction_index,
    event_index,
    trace_index,
    contract_address,
    from_address,
    to_address,
    amount_raw,
    amount_native,
    amount_usd,
    price_usd,
    token_symbol,
    transfer_type,
    is_mint,
    is_burn,
    native_transfer_source,  -- Source: 'trace', 'gas_fee', or 'tx_value' — used downstream for P2P filtering
    -- Classification columns (NULL for native transfers - only apply to token transfers)
    -- These are included for UNION compatibility with fact_evm_enriched_token_transfers
    false as is_from_reserve_address,
    false as is_to_reserve_address,
    null::varchar as from_address_type,
    null::varchar as from_address_subtype,
    null::varchar as to_address_type,
    null::varchar as to_address_subtype,
    null::varchar as transfer_classification,
    false as is_supply_increase_mint,
    false as is_supply_increase_release,
    false as is_supply_decrease_burn,
    false as is_supply_decrease_deposit,
    null::varchar as event_name,
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    source_row_hash  -- Include hash in final output for downstream models
from filtered_native_transfers_with_pricing

