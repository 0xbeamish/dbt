{{ config(
    alias="agg_address_balances",
    materialized="incremental",
    unique_key=["address", "contract_address", "block_timestamp", "artemis_chain_id"],
    incremental_strategy="merge",
    snowflake_warehouse="ETHEREUM_LG",
    enabled=false
) }}

-- CORE.UNIFIED: Cross-VM address token balances over time (AGGREGATE/DERIVED)
-- ⚠️ NOT IN PRODUCTION YET - Currently disabled, placeholder for future cross-VM analytics
--
-- FUTURE IMPLEMENTATION: This model will become a UNION ALL of VM-specific outputs:
--   select * from {{ ref("agg_evm_address_balances") }}  -- from core/evm/
--   union all
--   select * from {{ ref("agg_movevm_address_balances") }}  -- from core/movevm/
--   union all
--   select * from {{ ref("agg_hypercore_address_balances") }}  -- from core/hypercore/
--
-- CURRENT APPROACH: Use VM-specific outputs directly (core/evm/, core/movevm/, etc.)
--   - VM-specific outputs allow independent scaling by VM type
--   - Combining outputs provides more flexibility than unified base tables
--   - App-specific models consume from combined outputs when this is enabled
--
-- Purpose: Time-series balance tracking for addresses across all VM types
-- Input: Will union agg_evm_address_balances + agg_movevm_address_balances + etc. (from core/<vm>/)
-- Note: This is an aggregate table (derived via window functions), not a transactional fact
--
-- TODO: OPTIMIZATION OPPORTUNITY - Consider calculating directly from fact_transfers
--   - Current: fact_transfers → fact_address_credits/debits (materialized) → agg_address_balances
--   - Potential: fact_transfers → agg_address_balances (direct, using CTEs)
--   - Benefits: Eliminate 2 materialized tables, reduce storage/compute costs, simplify architecture
--   - Trade-off: No direct access to credits/debits (but they're only consumed by balances anyway)

with credit_and_debit as (
    select
        block_timestamp,
        block_date,  -- Use block_date for optimized filtering
        block_number,
        contract_address,
        address,
        credit_raw as flow_raw,
        credit_native as flow_native,
        credit_usd as flow_usd,
        chain,
        chain_id  -- Carry forward for future-proofing
    from {{ ref("fact_address_credits") }}
    {% if is_incremental() %}
        where block_date > (select max(block_date) from {{ this }})
    {% endif %}
    
    union all
    
    select
        block_timestamp,
        block_date,  -- Use block_date for optimized filtering
        block_number,
        contract_address,
        address,
        -debit_raw as flow_raw,  -- Negative for debits
        -debit_native as flow_native,
        -debit_usd as flow_usd,
        chain,
        chain_id  -- Carry forward for future-proofing
    from {{ ref("fact_address_debits") }}
    {% if is_incremental() %}
        where block_date > (select max(block_date) from {{ this }})
    {% endif %}
),

credit_and_debit_and_latest_balances as (
    select
        block_timestamp,
        block_date,  -- Carry forward block_date for optimized filtering
        block_number,
        contract_address,
        address,
        flow_raw,
        flow_native,
        flow_usd,
        chain,
        chain_id
    from credit_and_debit
    
    {% if is_incremental() %}
        union all
        
        -- Bring forward latest balance for addresses that have new activity
        select
            max(this.block_timestamp) as block_timestamp,
            max(this.block_number) as block_number,
            this.contract_address,
            this.address,
            max_by(this.balance_raw, this.block_timestamp) as flow_raw,
            max_by(this.balance_native, this.block_timestamp) as flow_native,
            max_by(this.balance_usd, this.block_timestamp) as flow_usd,
            this.chain,
            max_by(this.chain_id, this.block_timestamp) as chain_id
        from {{ this }} as this
        -- Only need to get balances for addresses that have had a credit or debit
        where exists (
            select 1
            from credit_and_debit cd 
            where cd.address = this.address
                and cd.contract_address = this.contract_address
                and cd.chain = this.chain
        )
        group by this.address, this.contract_address, this.chain
    {% endif %}
)

select
    block_timestamp,
    block_date,  -- Carry forward block_date for optimized joins and clustering
    block_number,
    contract_address,
    address,
    chain,
    chain_id,  -- EIP-155 chain ID (e.g., 'eip155:1') for future-proofing
    sum(flow_raw) over (
        partition by contract_address, address, chain, chain_id
        order by block_number, block_timestamp
        rows unbounded preceding
    ) as balance_raw,
    sum(flow_native) over (
        partition by contract_address, address, chain, chain_id
        order by block_number, block_timestamp
        rows unbounded preceding
    ) as balance_native,
    sum(flow_usd) over (
        partition by contract_address, address, chain, chain_id
        order by block_number, block_timestamp
        rows unbounded preceding
    ) as balance_usd,
    left(address, 5) as address_prefix  -- For anonymization/grouping
from credit_and_debit_and_latest_balances

