{% set lookback_days = var('lookback_days', 3) %}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='EVM', identifier='address_debits') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    alias="address_debits",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "trace_index", "artemis_chain_id", "address", "contract_address"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
    database="CORE",
    schema="EVM"
) }}

-- GOLD.UNIFIED: EVM address debit flows (outbound transfers)
-- Tracks all value flowing OUT OF addresses across all EVM chains
-- Operates on EVM transfers table (fact_evm_transfers from outputs/evm/)
--
-- NOTE: event_index and trace_index are included for:
--   - Unique key constraint (multiple transfers can occur in same transaction)
--   - Traceability (ability to join back to original transfer)
--   They are NOT used in balance calculations (agg_evm_address_balances aggregates them away)
--
-- INCREMENTAL STRATEGY: Hash-based incremental loading (propagates hash from upstream)
--   - Upstream model (fact_evm_transfers) provides source_row_hash
--   - Uses hash-based filtering to skip unchanged records
--   - Chain-aware logic handled upstream (new chains get full load)


with existing_chains as (
    -- Identify which chains already exist in the target table (for incremental runs only)
    {% if is_incremental() %}
        select distinct artemis_chain_id
        from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),

filtered_transfers as (
    -- Reference: outputs/evm/fact_evm_transfers.sql
    select * from {{ ref("fact_evm_transfers") }} t
    where t.is_valid_from_address = true  -- Use centralized address validation flag from fact_evm_transfers
        and t.is_valid_for_balances = true  -- Use centralized balance validity flag (includes amount_raw > 0 and block_date check)
        {% if is_incremental() %}

        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

        {% endif %}
)

select
    block_timestamp,
    block_date,  -- Carry forward block_date for optimized joins and clustering
    block_number,
    transaction_hash,
    transaction_index,
    event_index,  -- Included for unique_key constraint and traceability (not used in balance calculations)
    trace_index,  -- Included for unique_key constraint and traceability (not used in balance calculations)
    from_address as address,
    contract_address,
    -amount_raw as debit_raw,  -- Negative for debits (processed upstream for balance aggregation)
    -amount_native as debit_native,  -- Negative for debits (processed upstream for balance aggregation)
    -amount_usd as debit_usd,  -- Negative for debits (processed upstream for balance aggregation)
    token_symbol,
    transfer_type,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    vm_type,
    source_system,
    ingested_at,
    source_row_hash  -- Propagate hash from upstream for downstream models
from filtered_transfers

