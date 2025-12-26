{{ config(
    alias="fact_token_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id", "vm_type"],
    incremental_strategy="merge",
    snowflake_warehouse="ETHEREUM_LG",
    enabled=false
) }}

-- CORE.UNIFIED: Cross-VM token transfers
-- ⚠️ NOT IN PRODUCTION YET - Currently disabled, placeholder for future cross-VM analytics
--
-- FUTURE IMPLEMENTATION: This model will become a UNION ALL of VM-specific outputs:
--   select * from {{ ref("fact_evm_token_transfers") }}  -- from core/evm/
--   union all
--   select * from {{ ref("fact_movevm_token_transfers") }}  -- from core/movevm/
--   union all
--   select * from {{ ref("fact_hypercore_token_transfers") }}  -- from core/hypercore/
--
-- CURRENT APPROACH: Use VM-specific outputs directly (core/evm/, core/movevm/, etc.)
--   - VM-specific outputs allow independent scaling by VM type
--   - Combining outputs provides more flexibility than unified base tables
--   - App-specific models consume from combined outputs when this is enabled
--
-- Purpose: Single table for all cross-VM token transfers
-- Input: Will union fact_evm_token_transfers + fact_movevm_token_transfers + etc. (from core/<vm>/)
--
-- Implementation uses Hybrid Standardization Logic:
-- 1. Trust standard Transfer events (decoded log)
-- 2. Substitute Zero Address/tx_from_address for Issue/Redeem events

with token_transfers as (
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
        chain,
        vm_type,
        chain_id,  -- EIP-155 chain ID (e.g., 'eip155:1') for future-proofing
        source_system,
        ingested_at,
        
        -- CASE statements for managing USDT on Ethereum (Issue/Redeem events outside of ERC-20 standard)
        -- EVM-specific logic: Phase 2+ will add MoveVM, Hypercore, etc. token transfer standardization

        -- 1. STANDARDIZED FROM ADDRESS
        case
            -- EVM token transfer standardization
            when vm_type = 'evm' and event_name = 'Transfer' then decoded_log:"from"::string
            when vm_type = 'evm' and event_name = 'Issue' then '0x0000000000000000000000000000000000000000'  -- Zero Address (Mint)
            when vm_type = 'evm' and event_name = 'Redeem' then tx_from_address  -- Transaction Sender (Burner)
            -- Future: Add MoveVM token transfer standardization here
            -- when vm_type = 'movevm' and event_name = 'CoinTransfer' then decoded_log:"from"::string
            -- Future: Add Hypercore token transfer standardization here
            -- when vm_type = 'hypercore' and event_name = 'TokenTransfer' then decoded_log:"from"::string
            else decoded_log:"from"::string  -- Fallback
        end as from_address_raw,
        
        -- 2. STANDARDIZED TO ADDRESS
        case
            -- EVM token transfer standardization
            when vm_type = 'evm' and event_name = 'Transfer' then decoded_log:"to"::string
            when vm_type = 'evm' and event_name = 'Issue' then tx_from_address  -- Transaction Sender (Minter)
            when vm_type = 'evm' and event_name = 'Redeem' then '0x0000000000000000000000000000000000000000'  -- Zero Address (Burn)
            -- Future: Add MoveVM token transfer standardization here
            -- when vm_type = 'movevm' and event_name = 'CoinTransfer' then decoded_log:"to"::string
            -- Future: Add Hypercore token transfer standardization here
            -- when vm_type = 'hypercore' and event_name = 'TokenTransfer' then decoded_log:"to"::string
            else decoded_log:"to"::string  -- Fallback
        end as to_address_raw,
        
        -- 3. STANDARDIZED AMOUNT (Using appropriate field name per event)
        case
            -- EVM token transfer standardization
            when vm_type = 'evm' and event_name = 'Transfer' then try_to_number(decoded_log:"value"::string)
            when vm_type = 'evm' and event_name = 'Issue' then try_to_number(decoded_log:"amount"::string)
            when vm_type = 'evm' and event_name = 'Redeem' then try_to_number(decoded_log:"_amount"::string)
            -- Future: Add MoveVM token transfer standardization here
            -- when vm_type = 'movevm' and event_name = 'CoinTransfer' then try_to_number(decoded_log:"amount"::string)
            -- Future: Add Hypercore token transfer standardization here
            -- when vm_type = 'hypercore' and event_name = 'TokenTransfer' then try_to_number(decoded_log:"value"::string)
            else try_to_number(decoded_log:"value"::string)  -- Fallback
        end as amount_raw
        
    from {{ ref("fact_decoded_events") }}
    where is_token_transfer = true  -- Flag includes standard Transfer events and USDT Issue/Redeem
    {% if is_incremental() %}
        and block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from {{ this }}))
    {% endif %}
),
filtered_transfers as (
    -- Filter out transfers with invalid or zero amounts
    select *
    from token_transfers
    where amount_raw is not null
        and amount_raw > 0
),

-- Cross-chain pricing: Uses dim_daily_chain_token_prices (NextGen gold table)
-- No hardcoded chain filters - works for all chains automatically
-- This table already includes decimals and symbol, so no separate join needed
prices as (
    select 
        date,
        chain,
        contract_address,
        decimals,
        symbol,
        price
    from GOLD.DIMENSIONS.dim_daily_chain_token_prices
    -- TODO: Replace with ref("dim_daily_chain_token_prices") once on main branch
)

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
    coalesce(p.symbol, 'UNKNOWN') as token_symbol,
    'token' as transfer_type,  -- Standardized transfer type for union compatibility
    -- Mint/Burn flags (only relevant for token transfers)
    -- Mint: Issue event OR Transfer from zero address (standard ERC-20 mint) - EVM-specific logic
    -- Burn: Redeem event OR Transfer to zero address (standard ERC-20 burn) - EVM-specific logic
    -- Phase 2+: Add MoveVM, Hypercore, etc. mint/burn logic here
    --
    -- TODO/FUTURE: This conditional logic could be handled by an enhanced dim_events table
    --   that standardizes mint/burn detection across EVM (and eventually all VMs).
    --   The dimension table could include flags like is_mint_event, is_burn_event,
    --   mint_address_pattern, burn_address_pattern, etc. This would centralize the logic
    --   and make it easier to maintain as new event types are discovered.
    (
        -- EVM mint detection
        (tt.vm_type = 'evm' and tt.event_name = 'Issue')  -- USDT Issue event (non-standard mint)
        or lower(tt.from_address_raw) = lower('0x0000000000000000000000000000000000000000')  -- Standard ERC-20 mint (zero address)
        -- Future: Add MoveVM mint detection here
        -- or (tt.vm_type = 'movevm' and tt.event_name = 'CoinMint')
        -- Future: Add Hypercore mint detection here
        -- or (tt.vm_type = 'hypercore' and tt.event_name = 'TokenMint')
    ) as is_mint,
    (
        -- EVM burn detection
        (tt.vm_type = 'evm' and tt.event_name = 'Redeem')  -- USDT Redeem event (non-standard burn)
        or lower(tt.to_address_raw) = lower('0x0000000000000000000000000000000000000000')  -- Standard ERC-20 burn (zero address)
        -- Future: Add MoveVM burn detection here
        -- or (tt.vm_type = 'movevm' and tt.event_name = 'CoinBurn')
        -- Future: Add Hypercore burn detection here
        -- or (tt.vm_type = 'hypercore' and tt.event_name = 'TokenBurn')
    ) as is_burn,
    tt.chain,
    tt.vm_type,
    tt.chain_id,  -- Carry forward for future-proofing
    tt.source_system,
    tt.ingested_at
from filtered_transfers tt
left join prices p
    on tt.block_date = p.date
    and lower(tt.contract_address) = lower(p.contract_address)
    and tt.chain = p.chain  -- Match on chain for cross-chain support

