{{ config(
    alias="fact_native_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index", "artemis_chain_id", "vm_type"],
    incremental_strategy="merge",
    snowflake_warehouse="ETHEREUM_LG",
    enabled=false
) }}

-- CORE.UNIFIED: Cross-VM native token transfers
-- ⚠️ NOT IN PRODUCTION YET - Currently disabled, placeholder for future cross-VM analytics
--
-- FUTURE IMPLEMENTATION: This model will become a UNION ALL of VM-specific outputs:
--   select * from {{ ref("fact_evm_native_transfers") }}  -- from core/evm/
--   union all
--   select * from {{ ref("fact_movevm_native_transfers") }}  -- from core/movevm/
--   union all
--   select * from {{ ref("fact_hypercore_native_transfers") }}  -- from core/hypercore/
--
-- CURRENT APPROACH: Use VM-specific outputs directly (core/evm/, core/movevm/, etc.)
--   - VM-specific outputs allow independent scaling by VM type
--   - Combining outputs provides more flexibility than unified base tables
--   - App-specific models consume from combined outputs when this is enabled
--
-- Purpose: Single table for all cross-VM native transfers
-- Input: Will union fact_evm_native_transfers + fact_movevm_native_transfers + etc. (from core/<vm>/)
--
-- IMPORTANT DESIGN DECISIONS:
--
-- 1. FLAG LOCATION (is_native_transfer_from_trace, is_gas_fee, is_native_transfer_from_tx):
--    - Currently created in chains/evm/all/ for EVM chains (EVM-agnostic logic)
--    - If chain-specific logic is needed, flags should be moved to chain-specific layers
--    - Phase 2+: MoveVM, Hypercore will need their own flag logic in their respective unified layers
--
-- 2. NATIVE TOKEN contract_address CONSTRUCTION:
--    - CURRENT APPROACH: chain_id || ':native' (e.g., 'eip155:1:native' for Ethereum)
--    - LIMITATIONS: String concatenation is fragile, no validation, format hardcoded
--    - TODO/FUTURE: Use dimension table or macro for robust cross-VM construction
--    - Rationale: Native tokens don't have actual contract addresses, synthetic addresses needed

with native_transfers_from_traces as (
    -- Native transfers from traces
    -- Uses is_native_transfer_from_trace flag created upstream (EVM: chains/evm/all/, future: MoveVM/Hypercore layers)
    -- Flag encapsulates EVM-agnostic logic: tx_succeeded, trace_succeeded, type exclusions, value > 0
    -- Phase 2+: Will need vm_type-specific logic here for MoveVM, Hypercore, etc.
    select
        block_timestamp,
        block_date,  -- Use block_date from unified layer for optimized joins and clustering
        block_number,
        transaction_hash,  -- Standardized naming (from unified tables)
        transaction_index,  -- Standardized naming (from unified tables)
        -1 as event_index,  -- Native transfers come from traces/transactions, not events
        trace_index,
        from_address,
        to_address,
        value_precise_raw::float as amount_raw,
        value_precise_raw::float / 1e18 as amount_native,  -- Convert wei to native units
        chain,
        vm_type,
        source_system,
        ingested_at,
        null as fallback_price,
        -- Native token contract_address: Synthetic address for native tokens (no actual contract exists)
        -- CURRENT APPROACH: Simple string concatenation (chain_id || ':native')
        --   - Example: 'eip155:1:native' for Ethereum native token (ETH)
        --   - Format: '<chain_id>:native' where chain_id is EIP-155 format (e.g., 'eip155:1')
        -- LIMITATIONS: 
        --   - Fragile string concatenation with no validation
        --   - Format hardcoded throughout codebase
        --   - No single source of truth for native token address format
        -- TODO/FUTURE ENHANCEMENT: Use dimension table or macro for robust cross-VM construction
        --   - Option 1: dim_chain_metadata table with native_token_contract_address column
        --   - Option 2: Macro function: {{ native_token_contract_address(chain_id, vm_type) }}
        --   - Option 3: CASE statement mapping (chain, vm_type) to native token address format
        chain_id || ':native' as contract_address
    from {{ ref("fact_traces") }}
    where is_native_transfer_from_trace = true  -- Flag created upstream in Silver layer
    {% if is_incremental() %}
        and block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from {{ this }}))
    {% endif %}
),

gas_fees as (
    -- Gas fees you pay regardless of success (matches legacy)
    -- Uses is_gas_fee flag created upstream (EVM: chains/evm/all/, future: MoveVM/Hypercore layers)
    -- Flag encapsulates EVM-agnostic logic: gas_used > 0, gas_price is not null
    -- Phase 2+: Will need vm_type-specific logic here for MoveVM, Hypercore, etc.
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
        (t.gas_used * t.gas_price::float) as amount_raw,
        (t.gas_used * t.gas_price::float) / 1e9 as amount_native,  -- Convert gwei to native units
        t.chain,
        t.vm_type,
        t.source_system,
        t.ingested_at,
        null as fallback_price,
        -- Native token contract_address: Synthetic address (see native_transfers_from_traces CTE for details)
        t.chain_id || ':native' as contract_address
    from {{ ref("fact_transactions") }} t
    where t.is_gas_fee = true  -- Flag created upstream in Silver layer
    {% if is_incremental() %}
        and t.block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from {{ this }}))
    {% endif %}
),

native_transfers_from_transactions as (
    -- Native transfers from transaction value field (includes genesis transactions)
    -- Genesis transactions already included in silver_ethereum_transactions with fallback_price
    -- Uses is_native_transfer_from_tx flag created upstream (EVM: chains/evm/all/, future: MoveVM/Hypercore layers)
    -- Flag encapsulates EVM-agnostic logic: value > 0, valid addresses, not zero address, from != to
    -- Phase 2+: Will need vm_type-specific logic here for MoveVM, Hypercore, etc.
    select
        block_timestamp,
        block_date,  -- Use block_date from unified layer for optimized joins and clustering
        block_number,
        transaction_hash,  -- Standardized naming (from unified tables)
        transaction_index,  -- Standardized naming (from unified tables)
        -1 as event_index,  -- Native transfers come from transactions, not events
        -1 as trace_index,  -- Not from trace
        from_address,
        to_address,
        value::float as amount_raw,
        value::float / 1e18 as amount_native,  -- Convert wei to native units
        chain,
        vm_type,
        source_system,
        ingested_at,
        fallback_price,  -- Carry forward for genesis transactions ($0.31)
        -- Native token contract_address: Synthetic address (see native_transfers_from_traces CTE for details)
        chain_id || ':native' as contract_address
    from {{ ref("fact_transactions") }}
    where is_native_transfer_from_tx = true  -- Flag created upstream in Silver layer
    {% if is_incremental() %}
        and block_timestamp >= dateadd(day, -3, (select max(block_timestamp) from {{ this }}))
    {% endif %}
),

-- Cross-chain native token pricing (ETH, AVAX, BNB, etc.)
-- Native tokens are priced by coingecko_id directly (not contract_address)
-- Uses dim_daily_token_prices_by_id which is keyed by (coingecko_id, date)
-- Note: Native tokens use contract_address = 'eip155:<chain_id>:native' which doesn't exist in dim_daily_chain_token_prices
-- So we use dim_daily_token_prices_by_id instead (keyed by coingecko_id, not contract_address)
native_prices as (
    with chain_to_coingecko as (
        -- Map chain names to their native token coingecko_ids
        select 'ethereum' as chain, 'ethereum' as coingecko_id
        union all select 'avalanche', 'avalanche-2'
        union all select 'bsc', 'binancecoin'
        union all select 'polygon', 'matic-network'
        union all select 'arbitrum', 'arbitrum'
        union all select 'optimism', 'optimism'
        union all select 'base', 'base'
        -- Add more chains as they're added to unified tables
    )
    select
        p.date,
        c.chain,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_to_coingecko c
        on p.coingecko_id = c.coingecko_id
),

all_native_transfers as (
    select * from native_transfers_from_traces
    union all
    select * from gas_fees
    union all
    select * from native_transfers_from_transactions
)

select
    nt.block_timestamp,
    nt.block_date,  -- Carry forward block_date for optimized joins and clustering
    nt.block_number,
    nt.transaction_hash,
    nt.transaction_index,
    nt.event_index,  -- Already set to -1 in CTEs (native transfers come from traces/transactions, not events)
    nt.trace_index,
    nt.contract_address,  -- Synthetic native token address: '<chain_id>:native' (e.g., 'eip155:1:native' for Ethereum)
    -- NOTE: This is a synthetic address since native tokens don't have contract addresses
    -- Format constructed as chain_id || ':native' (see CTEs above for limitations and future enhancement plans)
    nt.from_address,
    nt.to_address,
    nt.amount_raw::float as amount_raw,
    nt.amount_native::float as amount_native,
    -- Pricing: Use CoinGecko price if available, otherwise fallback_price from upstream
    -- Example: fallback_price is set in bronze layer for ethereum genesis transactions ($0.31), null for others
    nt.amount_raw::float * coalesce(np.price, nt.fallback_price, 0) as amount_usd,
    coalesce(np.price, nt.fallback_price, 0) as price_usd,
    null as token_symbol,  -- Native tokens don't have symbol in this context
    'native' as transfer_type,  -- Standardized transfer type for union compatibility
    nt.chain,
    nt.vm_type,
    nt.chain_id,  -- EIP-155 chain ID (already used for contract_address construction)
    nt.source_system,
    nt.ingested_at
from all_native_transfers nt
left join native_prices np
    on nt.block_date = np.date
    and nt.chain = np.chain
where nt.block_date < to_date(sysdate())  -- Exclude today (incomplete data)
    and nt.amount_raw > 0

