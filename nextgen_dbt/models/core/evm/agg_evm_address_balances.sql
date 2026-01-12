{{ config(
    alias="address_balances",
    materialized="incremental",
    unique_key=["address", "contract_address", "block_date", "artemis_chain_id"],
    incremental_strategy="merge",
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="CORE",
    schema="EVM"
) }}

-- GOLD.UNIFIED: EVM address token balances over time (AGGREGATE/DERIVED)
-- Calculates running balance from credits and debits using window functions
-- Operates on EVM credits/debits tables (fact_evm_address_credits, fact_evm_address_debits from outputs/evm/)
-- Note: This is an aggregate table (derived via window functions), not a transactional fact
--
-- TODO: OPTIMIZATION OPPORTUNITY - Consider calculating directly from fact_evm_transfers
--   - Current: fact_evm_transfers → fact_evm_address_credits/debits (materialized) → agg_evm_address_balances
--   - Potential: fact_evm_transfers → agg_evm_address_balances (direct, using CTEs)
--   - Benefits: Eliminate 2 materialized tables, reduce storage/compute costs, simplify architecture
--   - Trade-off: No direct access to credits/debits (but they're only consumed by balances anyway)

{% set lookback_days = var('lookback_days', 3) %}

with credit_and_debit as (
    -- Credits: Positive amounts (already processed upstream in fact_evm_address_credits)
    select
        block_date,  -- Use block_date for date granularity (aligns with unique_key)
        block_number,
        contract_address,
        address,
        credit_raw as flow_raw,  -- Already positive (no negation needed)
        credit_native as flow_native,  -- Already positive (no negation needed)
        credit_usd as flow_usd,  -- Already positive (no negation needed)
        artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        vm_type  -- VM type for cross-VM support (evm, movevm, hypercore, etc.)
    -- Reference: outputs/evm/fact_evm_address_credits.sql
    from {{ ref("fact_evm_address_credits") }} c
    where {{ chain_aware_incremental_filter(
        'c',
        ['transaction_hash', 'event_index', 'trace_index'],
        date_column='block_date',
        hash_column=none,
        lookback_days=lookback_days
        ) }}

    union all

    -- Debits: Negative amounts (already processed upstream in fact_evm_address_debits)
    select
        block_date,  -- Use block_date for date granularity (aligns with unique_key)
        block_number,
        contract_address,
        address,
        debit_raw as flow_raw,  -- Already negative (processed upstream)
        debit_native as flow_native,  -- Already negative (processed upstream)
        debit_usd as flow_usd,  -- Already negative (processed upstream)
        artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        vm_type  -- VM type for cross-VM support (evm, movevm, hypercore, etc.)
    -- Reference: outputs/evm/fact_evm_address_debits.sql
    from {{ ref("fact_evm_address_debits") }} d
    where {{ chain_aware_incremental_filter(
            'd',
            ['transaction_hash', 'event_index', 'trace_index'],
            date_column='block_date',
            hash_column=none,
            lookback_days=lookback_days
        ) }}
),

credit_and_debit_and_latest_balances as (
    select
        block_date,  -- Use block_date for date granularity (aligns with unique_key)
        block_number,
        contract_address,
        address,
        flow_raw,
        flow_native,
        flow_usd,
        artemis_chain_id,
        vm_type  -- VM type for cross-VM support (evm, movevm, hypercore, etc.)
    from credit_and_debit

    {% if is_incremental() %}
        union all

        -- Bring forward latest balance for addresses that have new activity
        select
            max(this.block_date) as block_date,
            max(this.block_number) as block_number,
            this.contract_address,
            this.address,
            max_by(this.balance_raw, this.block_date) as flow_raw,
            max_by(this.balance_native, this.block_date) as flow_native,
            max_by(this.balance_usd, this.block_date) as flow_usd,
            this.artemis_chain_id,
            this.vm_type  -- VM type for cross-VM support (evm, movevm, hypercore, etc.)
        from {{ this }} as this
        -- Only need to get balances for addresses that have had a credit or debit
        where exists (
            select 1
            from credit_and_debit cd
            where cd.address = this.address
                and cd.contract_address = this.contract_address
                and cd.artemis_chain_id = this.artemis_chain_id
                and cd.vm_type = this.vm_type
        )
        group by this.address, this.contract_address, this.artemis_chain_id, this.vm_type
    {% endif %}
)

select
    block_date,  -- Use block_date for date granularity (aligns with unique_key and clustering)
    block_number,
    contract_address,
    address,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    vm_type,  -- VM type for cross-VM support (evm, movevm, hypercore, etc.)
    sum(flow_raw) over (
        partition by contract_address, address, artemis_chain_id, vm_type
        order by block_date, block_number
        rows unbounded preceding
    ) as balance_raw,
    sum(flow_native) over (
        partition by contract_address, address, artemis_chain_id, vm_type
        order by block_date, block_number
        rows unbounded preceding
    ) as balance_native,
    sum(flow_usd) over (
        partition by contract_address, address, artemis_chain_id, vm_type
        order by block_date, block_number
        rows unbounded preceding
    ) as balance_usd,
    left(address, 5) as address_prefix  -- For anonymization/grouping
from credit_and_debit_and_latest_balances

