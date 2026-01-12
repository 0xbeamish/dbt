{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="ETHEREUM"
) }}

-- Silver layer: Standardized transactions (includes genesis + regular transactions)
-- Schema standardization done 100% in Bronze layer
-- Silver only unions bronze tables and adds chain/chain_id metadata

{% set lookback_days = var('lookback_days', 3) %}

with bronze_transactions as (
    -- Reference: flipside/bronze/bronze_ethereum_transactions.sql
    select * from {{ ref("bronze_ethereum_transactions") }}
    where {{ date_based_incremental_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

bronze_genesis as (
    -- Reference: flipside/bronze/bronze_ethereum_genesis_transactions.sql
    -- NOTE: Genesis transactions have a fixed date (2015-07-29) and should never be included in incremental runs
    -- The date_based_incremental_filter will exclude them in incremental runs (they're from 2015, well before any recent data)
    -- They will only be included during full refresh runs (when is_incremental() = false)
    select * from {{ ref("bronze_ethereum_genesis_transactions") }}
    where {{ date_based_incremental_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

unified_txns as (
    -- Union all bronze tables (schemas aligned in Bronze layer)
    -- Use SELECT * since schemas are standardized in Bronze
    select * from bronze_transactions
    union all
    select * from bronze_genesis
)

select
    -- Explicit schema selection for clarity and to add computed columns
    -- Column order matches Bronze (excluding fact_transactions_id)
    block_number,
    block_timestamp,
    block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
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
    l1_fee,  -- NULL for L1 chains
    l1_transaction_metadata,  -- NULL for L1 chains
    -- Chain metadata (carried forward from Bronze)
    artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
    vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
    -- Carry forward metadata
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from unified_txns
where {{ hash_based_incremental_filter('transaction_hash', hash_column='source_row_hash') }}

