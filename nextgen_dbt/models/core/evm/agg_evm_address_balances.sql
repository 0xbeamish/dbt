{% set lookback_days = var('lookback_days', 3) %}


{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='EVM', identifier='address_balances') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}


{{ config(
    alias="address_balances",
    materialized="incremental",
    unique_key=["address", "contract_address", "block_date", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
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
    {% if not is_incremental() %}

    where 1=1

    {% else %}

    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

    {% endif %}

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
    {% if not is_incremental() %}

    where 1=1

    {% else %}

    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

    {% endif %}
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
),

balances_base as (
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
),

-- ============================================================================
-- ADDRESS CLASSIFICATION (for stablecoin circulating supply tracking)
-- ============================================================================
-- Classify addresses to identify special addresses (treasury/reserve, bridges)
-- that should be excluded from circulating supply calculations.
-- Uses protocol_contracts dimension to identify:
-- - Treasury addresses: Pre-minted reserves not yet in circulation
-- - Bridge addresses: Tokens that have moved to other chains
-- These addresses hold tokens that are included in total supply but excluded from circulating supply.

address_classification as (
    select
        b.*,
        pc.contract_type as address_type,          -- 'treasury', 'bridge', 'token', NULL (user)
        pc.contract_subtype as address_subtype,    -- More specific classification
        pc.parent_contract_address,                -- Links reserve to its token
        -- Flag if this address is a reserve for THIS specific token
        -- (must match parent_contract_address to avoid false positives)
        (
            pc.contract_address is not null
            and pc.parent_contract_address = b.contract_address
            and pc.contract_type in ('treasury', 'bridge')
        ) as is_reserve_for_this_token
    from balances_base b
    left join {{ ref("gold_protocol_contracts") }} pc
        on lower(b.address) = lower(pc.contract_address)
        and b.artemis_chain_id = pc.artemis_chain_id
        and pc.is_current = true
)

select
    -- ============================================================================
    -- CORE IDENTIFIERS
    -- ============================================================================
    block_date,
    block_number,
    contract_address,
    address,
    artemis_chain_id,
    vm_type,

    -- ============================================================================
    -- TOTAL BALANCES (includes reserves, for auditing and total supply)
    -- ============================================================================
    balance_raw,
    balance_native,
    balance_usd,

    -- ============================================================================
    -- NEW: ADDRESS CLASSIFICATION
    -- ============================================================================
    address_type,          -- 'treasury', 'bridge', 'token', NULL (user)
    address_subtype,       -- More specific classification
    is_reserve_for_this_token,  -- TRUE if this address is a reserve for this token

    -- ============================================================================
    -- NEW: CIRCULATING BALANCES (excludes reserves, for supply metrics)
    -- ============================================================================
    -- This is the key column for circulating supply calculations
    -- Reserves are set to 0, all other balances pass through
    case
        when is_reserve_for_this_token then 0
        else balance_native
    end as balance_circulating_native,

    case
        when is_reserve_for_this_token then 0
        else balance_usd
    end as balance_circulating_usd,

    -- ============================================================================
    -- UTILITY
    -- ============================================================================
    address_prefix  -- For anonymization/grouping
from address_classification

