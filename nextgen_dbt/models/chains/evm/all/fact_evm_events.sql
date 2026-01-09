{{ config(
    alias="fact_evm_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "event_index", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="EVM"
) }}

-- GOLD.UNIFIED: Cross-chain EVM event logs
-- Phase 1: Ethereum, Kaia, Abstract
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

unified_events as (
    -- Union all EVM chain gold tables (schemas aligned in Gold layer)
    -- Reference: chains/evm/ethereum/flipside/gold/gold_ethereum_events.sql
    select * from {{ ref("gold_ethereum_events") }} ge
    where {{ chain_aware_incremental_filter(
        'ge',
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    UNION ALL
    -- Reference: chains/evm/kaia/dune/gold/gold_kaia_events.sql
    select * from {{ ref("gold_kaia_events") }} ge_kaia
    where {{ chain_aware_incremental_filter(
        'ge_kaia',
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    UNION ALL
    -- Reference: chains/evm/abstract/goldsky/gold/gold_abstract_events.sql
    select * from {{ ref("gold_abstract_events") }} ge_abstract
    where {{ chain_aware_incremental_filter(
        'ge_abstract',
        ['transaction_hash', 'event_index'],
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    -- Future: Add more chains (each uses the same macro for clean, maintainable code)
    {# UNION ALL
    select * from {{ ref("gold_base_events") }} ge_base
        where {{ chain_aware_incremental_filter(
            'ge_base',
            ['transaction_hash', 'event_index'],
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    UNION ALL
    select * from {{ ref("gold_arbitrum_events") }} ge_arb
        where {{ chain_aware_incremental_filter(
            'ge_arb',
            ['transaction_hash', 'event_index'],
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    UNION ALL
    select * from {{ ref("gold_optimism_events") }} ge_opt
        where {{ chain_aware_incremental_filter(
            'ge_opt',
            ['transaction_hash', 'event_index'],
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    -- etc.
    #}
)

select
    -- Columns from gold tables (schemas aligned across all EVM chains, matching gold_ethereum_events.sql order)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,
    tx_succeeded,
    topic_data,
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    tx_to_address,  -- Transaction recipient address (for future investigations)
    tx_from_address,  -- Transaction sender address (for USDT Issue/Redeem standardization)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash
    -- Note: is_token_transfer flag computed downstream in fact_evm_decoded_events using event_name
    -- This allows for cleaner, more maintainable logic using dimension table event names
from unified_events

