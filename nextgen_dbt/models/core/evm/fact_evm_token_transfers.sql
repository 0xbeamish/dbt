{{ config(
    alias="token_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="CORE",
    schema="EVM"
) }}

-- GOLD.UNIFIED: EVM token transfers
-- Extracts Transfer events from decoded events and joins to pricing
-- Operates on EVM decoded events table (fact_evm_decoded_events from outputs/evm/)
-- Phase 1: EVM only (ERC-20 Transfer events + USDT Issue/Redeem events)
--
-- Implementation uses Hybrid Standardization Logic:
-- 1. Trust standard Transfer events (decoded log)
-- 2. Substitute Zero Address/tx_from_address for Issue/Redeem events
--
-- INCREMENTAL STRATEGY: Two-stage chain-aware hash-based incremental loading
--   Stage 1 (token_transfers CTE): Filter using upstream hash (chain-aware, efficient)
--     - New chains: Full load (all historical data, no hash check)
--     - Existing chains: Hash-based incremental (only changed records from upstream)
--   Stage 2 (filtered_transfers_with_pricing CTE): Filter using enrichment hash (detects pricing changes)
--     - New chains: All data from stage 1 passes (already filtered)
--     - Existing chains: Check if enrichment hash changed (catches pricing updates)
--   This ensures:
--     - Efficient filtering before pricing enrichment (reduces enrichment overhead)
--     - Pricing change detection (price updates trigger reprocessing)
--     - Chain-aware logic preserved (new chains get full load)

{% set lookback_days = var('lookback_days', 3) %}

with existing_chains as (
    -- Identify which chains already exist in the target table (for incremental runs only)
    {% if is_incremental() %}
        select distinct artemis_chain_id
        from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),

token_transfers as (
    -- Token transfers from ERC-20 Transfer events and USDT Issue/Redeem events
    -- Uses is_token_transfer flag created upstream (includes USDT Issue/Redeem)
    -- Standardization logic handles both standard Transfer events and non-standard USDT events
    select
        block_timestamp,
        block_date,  -- Use block_date from unified layer for optimized joins and clustering
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        event_name,  -- For standardization logic (Transfer, Issue, Redeem)
        tx_from_address,  -- For Mint/Burn standardization (USDT Issue/Redeem)
        decoded_log,
        artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        vm_type,
        source_system,
        ingested_at,
        source_row_hash,  -- Upstream hash from fact_evm_decoded_events
        
        -- CASE statements for managing USDT on Ethereum (Issue/Redeem events outside of ERC-20 standard)

        -- 1. STANDARDIZED FROM ADDRESS
        case
            when event_name = 'Transfer' then decoded_log:"from"::string
            when event_name = 'Issue' then '0x0000000000000000000000000000000000000000'  -- Zero Address (Mint)
            when event_name = 'Redeem' then tx_from_address  -- Transaction Sender (Burner)
            else decoded_log:"from"::string  -- Fallback
        end as from_address_raw,
        
        -- 2. STANDARDIZED TO ADDRESS
        case
            when event_name = 'Transfer' then decoded_log:"to"::string
            when event_name = 'Issue' then tx_from_address  -- Transaction Sender (Minter)
            when event_name = 'Redeem' then '0x0000000000000000000000000000000000000000'  -- Zero Address (Burn)
            else decoded_log:"to"::string  -- Fallback
        end as to_address_raw,
        
        -- 3. STANDARDIZED AMOUNT (Using appropriate field name per event)
        case
            when event_name = 'Transfer' then try_to_number(decoded_log:"value"::string)
            when event_name = 'Issue' then try_to_number(decoded_log:"amount"::string)
            when event_name = 'Redeem' then try_to_number(decoded_log:"_amount"::string)
            else try_to_number(decoded_log:"value"::string)  -- Fallback
        end as amount_raw
        
    -- Reference: outputs/evm/fact_evm_decoded_events.sql
    -- Stage 1: Filter using upstream hash (chain-aware, efficient)
    -- This reduces data volume before expensive pricing enrichment operations
    from {{ ref("fact_evm_decoded_events") }} de
    where de.is_token_transfer = true  -- Flag includes standard Transfer events and USDT Issue/Redeem
        and {{ chain_aware_incremental_filter(
            'de',
            ['transaction_hash', 'event_index'],
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
),
filtered_transfers as (
    -- Filter out transfers with invalid or zero amounts
    select *
    from token_transfers
    where amount_raw is not null
        and amount_raw > 0
),

-- Cross-chain pricing: Uses daily_token_prices_by_chain (NextGen gold table)
-- Join strategy uses coingecko_id as the primary join key for better performance and alignment
-- This table already includes decimals, symbol, and coingecko_id, so no separate join needed
--
-- L2 ARCHITECTURE: Use Chain Identity ID (coingecko_id) for finding ecosystem tokens
--   - This separates "Chain Identity" (governance token, ecosystem tokens) from "Gas Token" (used in fact_evm_native_transfers)
--   - For L2s: coingecko_id = 'abstract' (for Abstract ecosystem tokens), gas_token_coingecko_id = 'ethereum' (for gas pricing)
--   - For L1s: coingecko_id = gas_token_coingecko_id (same value)
--
-- Implementation:
--   1. Get coingecko_id (Chain Identity) from dim_chains (via artemis_chain_id)
--   2. Join prices table using coingecko_id (natural key for token prices)
--   3. Final join uses (date, contract_address, artemis_chain_id) for precise token matching
-- Benefits:
--   - More direct relationship (coingecko_id is the natural key for token prices)
--   - Better alignment with how pricing data is organized (keyed by coingecko_id)
--   - Consistent with native_transfers pricing approach (uses coingecko_id)
chain_metadata as (
    -- L2 ARCHITECTURE: Use Chain Identity ID (coingecko_id) for finding ecosystem tokens
    --   - This separates "Chain Identity" (governance token, ecosystem tokens) from "Gas Token" (used in fact_evm_native_transfers)
    --   - For L2s: coingecko_id = 'abstract' (for Abstract ecosystem tokens), gas_token_coingecko_id = 'ethereum' (for gas pricing)
    --   - For L1s: coingecko_id = gas_token_coingecko_id (same value)
    select 
        artemis_chain_id,
        coingecko_id as chain_ecosystem_id  -- Use Chain Identity ID for ecosystem tokens
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),
prices as (
    -- Join using the ecosystem ID (not gas token ID)
    select 
        p.date,
        c.artemis_chain_id,
        p.contract_address,
        p.decimals,
        p.symbol,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        -- Join using the ecosystem ID
        on p.coingecko_id = c.chain_ecosystem_id
),

transfers_with_pricing as (
    select
        tt.block_timestamp,
    tt.block_date,  -- Carry forward block_date for optimized joins and clustering
    tt.block_number,
    tt.transaction_hash,
    tt.transaction_index,
    tt.event_index,
    -1 as trace_index,  -- Token transfers come from events, not traces
    tt.contract_address,
    lower(tt.from_address_raw) as from_address, -- re-lower to ensure we're standardizing output of event logs
    lower(tt.to_address_raw) as to_address, -- re-lower to ensure we're standardizing output of event logs
    tt.amount_raw,
    tt.amount_raw / pow(10, coalesce(p.decimals, 18)) as amount_native,
    (tt.amount_raw / pow(10, coalesce(p.decimals, 18))) * coalesce(p.price, 0) as amount_usd,
    coalesce(p.price, 0) as price_usd,
    coalesce(p.symbol, 'UNMAPPED') as token_symbol,
    'token' as transfer_type,  -- Standardized transfer type for union compatibility
    -- Mint/Burn flags (only relevant for token transfers)
    -- Mint: Issue event OR Transfer from zero address (standard ERC-20 mint)
    -- Burn: Redeem event OR Transfer to zero address (standard ERC-20 burn)
    --
    -- TODO/FUTURE: This conditional logic could be handled by an enhanced dim_events table
    --   that standardizes mint/burn detection across EVM (and eventually all VMs).
    --   The dimension table could include flags like is_mint_event, is_burn_event,
    --   mint_address_pattern, burn_address_pattern, etc. This would centralize the logic
    --   and make it easier to maintain as new event types are discovered.
    (
        tt.event_name = 'Issue'  -- USDT Issue event (non-standard mint)
        or lower(tt.from_address_raw) = lower('0x0000000000000000000000000000000000000000')  -- Standard ERC-20 mint
    ) as is_mint,
    (
        tt.event_name = 'Redeem'  -- USDT Redeem event (non-standard burn)
        or lower(tt.to_address_raw) = lower('0x0000000000000000000000000000000000000000')  -- Standard ERC-20 burn
    ) as is_burn,
    tt.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    tt.vm_type,
    tt.source_system,
    tt.ingested_at,
    tt.source_row_hash as upstream_source_row_hash,  -- Preserve upstream hash for lineage
    -- Compute new hash including pricing enrichment fields
    -- This ensures rows are reprocessed when pricing data is updated (e.g., price corrections, new price data)
    -- Hash includes: upstream hash + price + decimals + symbol
    md5(concat_ws('|',
        tt.source_row_hash,  -- Upstream hash (base transfer content)
        coalesce(p.price::varchar, ''),  -- Price from pricing table (detects price updates)
        coalesce(p.decimals::varchar, ''),  -- Decimals from pricing table (detects decimals updates)
        coalesce(p.symbol::varchar, '')  -- Symbol from pricing table (detects symbol updates)
    )) as source_row_hash  -- New hash including pricing enrichment (used for incremental filtering)
from filtered_transfers tt
left join prices p
    on tt.block_date = p.date
    and lower(tt.contract_address) = lower(p.contract_address)
    and tt.artemis_chain_id = p.artemis_chain_id  -- Match on artemis_chain_id for cross-chain support
),

filtered_transfers_with_pricing as (
    -- Stage 2: Filter using enrichment hash (detects pricing changes)
    -- For new chains: All data from stage 1 passes (already filtered, full load)
    -- For existing chains: Check if enrichment hash changed (catches pricing updates)
    -- Uses chain_aware_incremental_filter with the new hash that includes pricing
    select * from transfers_with_pricing twp
    where {{ chain_aware_incremental_filter(
        'twp',
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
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
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    source_row_hash  -- Include hash in final output for downstream models
from filtered_transfers_with_pricing

