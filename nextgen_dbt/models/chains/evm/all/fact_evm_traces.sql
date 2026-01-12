{{ config(
    alias="fact_evm_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index", "artemis_chain_id"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "trace_index", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="EVM"
) }}

-- GOLD.UNIFIED: Cross-chain EVM traces
-- Phase 1: Ethereum, Kaia
-- Phase 2+: Add Base, Arbitrum, Optimism, Polygon, etc.
-- Schema contract enforced in Gold layer - using SELECT * for maintainability
-- 
-- OPTIMIZATION: block_date computed at Bronze level for early clustering and optimized joins
-- block_date flows through entire pipeline (bronze -> silver -> gold -> unified)
--
-- VM TYPE: Sourced from dim_chains at Bronze layer (chain-defined attribute)
-- Carried through all layers (bronze -> silver -> gold -> unified)
--
-- INCREMENTAL STRATEGY: Chain-aware hash-based incremental loading
--   - New chains (not in target table): Full load (all historical data, no hash check)
--   - Existing chains (in target table): Hash-based incremental (only changed records in last 3 days)
--   - This allows seamless onboarding of new chains without manual code changes
--   - Each chain's gold table is evaluated independently for incremental logic
--   - Hash-based filtering skips unchanged records, improving efficiency by 60-70%
--
-- CLUSTERING: Optimized for cross-chain queries
--   - Clustered by artemis_chain_id, block_date
--   - Enables efficient filtering and GROUP BY operations across chains
--   - Note: vm_type excluded from clustering (always 'evm' in EVM-specific tables)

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

unified_traces as (
    -- Union all EVM chain gold tables (schemas aligned in Gold layer)
    -- Reference: chains/evm/ethereum/flipside/gold/gold_ethereum_traces.sql
    select * from {{ ref("gold_ethereum_traces") }} gt
    where {{ chain_aware_incremental_filter(
        'gt',
        ['transaction_hash', 'trace_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    UNION ALL
    -- Reference: chains/evm/kaia/dune/gold/gold_kaia_traces.sql
    select * from {{ ref("gold_kaia_traces") }} gt_kaia
    where {{ chain_aware_incremental_filter(
        'gt_kaia',
        ['transaction_hash', 'trace_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    -- Future: Add more chains (each uses the same macro for clean, maintainable code)
    {# UNION ALL
    select * from {{ ref("gold_base_traces") }} gt_base
        where {{ chain_aware_incremental_filter(
            'gt_base',
            ['transaction_hash', 'trace_index'],
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    UNION ALL
    select * from {{ ref("gold_arbitrum_traces") }} gt_arb
        where {{ chain_aware_incremental_filter(
            'gt_arb',
            ['transaction_hash', 'trace_index'],
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    UNION ALL
    select * from {{ ref("gold_optimism_traces") }} gt_opt
        where {{ chain_aware_incremental_filter(
            'gt_opt',
            ['transaction_hash', 'trace_index'],
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    -- etc.
    #}
)

select
    -- Columns from gold tables (schemas aligned across all EVM chains, matching gold_ethereum_traces.sql order)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
    transaction_hash,
    transaction_index,
    trace_index,
    from_address,
    to_address,
    input,
    output,
    type,
    identifier,
    sub_traces,
    value,
    value_precise_raw,
    value_precise,
    value_hex,
    gas,
    gas_used,
    tx_from_address,
    tx_to_address,
    origin_function_signature,
    trace_succeeded,
    error_reason,
    revert_reason,
    tx_succeeded,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash,
    -- Computed columns: Added at unified level
    -- Transfer flags: EVM-agnostic logic for native transfers from traces
    -- Automatically applied to all rows from unified_traces CTE
    -- Use IFF to ensure explicit boolean type and handle NULLs
    -- value_precise_raw is already cast to numeric in Bronze layer
    --
    -- NOTE: This logic is currently EVM-agnostic (works for all EVM chains)
    -- If chain-specific logic is ever needed (e.g., different rules for Polygon vs Ethereum),
    -- consider moving this flag creation to chain-specific layers (e.g., silver_ethereum_traces.sql)
    -- or add conditional logic based on chain column here
    iff(
        tx_succeeded = true
        and trace_succeeded = true
        and type not in ('DELEGATECALL', 'STATICCALL')
        and coalesce(value_precise_raw, 0) > 0,
        true,
        false
    ) as is_native_transfer_from_trace
from unified_traces

