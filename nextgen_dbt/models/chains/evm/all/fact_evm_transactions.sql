{{ config(
    alias="fact_evm_transactions",
    materialized="incremental",
    unique_key=["transaction_hash", "artemis_chain_id"],
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "artemis_chain_id", "ingested_at"],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="EVM"
) }}

-- GOLD.UNIFIED: Cross-chain EVM transactions
-- Phase 1: Ethereum (includes genesis transactions), Kaia, Abstract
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

unified_transactions as (
    -- Union all EVM chain gold tables (schemas aligned in Gold layer)
    -- Reference: chains/evm/ethereum/flipside/gold/gold_ethereum_transactions.sql
    select * from {{ ref("gold_ethereum_transactions") }} gtx
    where {{ chain_aware_incremental_filter(
        'gtx',
        'transaction_hash',
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    UNION ALL
    -- Reference: chains/evm/kaia/dune/gold/gold_kaia_transactions.sql
    select * from {{ ref("gold_kaia_transactions") }} gtx_kaia
    where {{ chain_aware_incremental_filter(
        'gtx_kaia',
        'transaction_hash',
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    UNION ALL
    -- Reference: chains/evm/abstract/goldsky/gold/gold_abstract_transactions.sql
    select * from {{ ref("gold_abstract_transactions") }} gtx_abstract
    where {{ chain_aware_incremental_filter(
        'gtx_abstract',
        'transaction_hash',
        date_column='block_date',
        hash_column='source_row_hash',
        lookback_days=lookback_days
    ) }}
    
    -- Future: Add more chains (each uses the same macro for clean, maintainable code)
    {# UNION ALL
    select * from {{ ref("gold_base_transactions") }} gtx_base
        where {{ chain_aware_incremental_filter(
            'gtx_base',
            'transaction_hash',
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    UNION ALL
    select * from {{ ref("gold_arbitrum_transactions") }} gtx_arb
        where {{ chain_aware_incremental_filter(
            'gtx_arb',
            'transaction_hash',
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    UNION ALL
    select * from {{ ref("gold_optimism_transactions") }} gtx_opt
        where {{ chain_aware_incremental_filter(
            'gtx_opt',
            'transaction_hash',
            date_column='block_date',
            hash_column='source_row_hash',
            lookback_days=lookback_days
        ) }}
    -- etc.
    #}
)

select
    -- Columns from gold tables (schemas aligned across all EVM chains, matching gold_ethereum_transactions.sql order)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze (computed at bronze level for early clustering)
    transaction_hash,
    from_address,
    to_address,
    origin_function_signature,
    value,
    value_precise_raw,
    value_precise,
    tx_fee,
    tx_fee_precise,
    tx_succeeded,
    tx_type,
    nonce,
    transaction_index,
    input_data,
    gas_price,
    effective_gas_price,
    gas_used,
    gas_limit,
    cumulative_gas_used,
    max_fee_per_gas,
    max_priority_fee_per_gas,
    blob_versioned_hashes,
    max_fee_per_blob_gas,
    blob_gas_used,
    blob_gas_price,
    y_parity,
    access_list,
    authorization_list,
    r,
    s,
    v,
    fallback_price,
    l1_fee,  -- L1 fee for L2 chains (NULL for L1 chains). Used in revenue: fees = (gas_price * gas_used) + l1_fee
    l1_transaction_metadata,  -- L1 transaction metadata JSON for L2 chains (NULL for L1 chains)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
    vm_type,  -- Chain-defined VM type from dimension table (carried through from Bronze)
    source_system,
    ingested_at,
    updated_at,
    source_row_hash,
    -- Computed columns: Added at unified level
    -- Transfer flags: EVM-agnostic logic for native transfers and gas fees
    -- Automatically applied to all rows from unified_transactions CTE
    --
    -- NOTE: This logic is currently EVM-agnostic (works for all EVM chains)
    -- If chain-specific logic is ever needed (e.g., different rules for Polygon vs Ethereum),
    -- consider moving this flag creation to chain-specific layers (e.g., silver_ethereum_transactions.sql)
    -- or add conditional logic based on chain column here
    (value > 0
        and to_address is not null
        and lower(to_address) not in (lower('0x0000000000000000000000000000000000000000'))
        and lower(from_address) != lower(to_address)) as is_native_transfer_from_tx,
    (gas_used > 0 and gas_price is not null) as is_gas_fee
from unified_transactions

