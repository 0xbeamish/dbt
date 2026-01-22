{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_genesis_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    database="BRONZE",
    schema="ETHEREUM"
) }}

-- Bronze layer: Genesis transactions for Ethereum (July 29, 2015)
-- Schema-aligned with bronze_ethereum_transactions for seamless union in Silver
-- Initial ETH allocations on launch day - flows into silver_ethereum_transactions
--
-- PRICING STRATEGY: Inject fallback price directly ($0.31 for pre-market data period)
--   - No market data exists for genesis period (block_timestamp <= '2015-07-29')
--   - Fallback price: $0.31 (approximate initial ETH price at launch)
--   - When applying CoinGecko pricing later, use: COALESCE(coingecko_price, fallback_price)
--   - This ensures genesis transactions preserve the fallback price

with raw_genesis as (
    select * from {{ ref("raw_ethereum_genesis_transactions") }}
    -- Genesis transactions are static (single date: 2015-07-29)
    -- Only need to filter on first run or if source changes
    {% if is_incremental() %}
        where tx_hash not in (select transaction_hash from {{ this }})  -- RAW uses tx_hash, target uses transaction_hash
    {% endif %}
),

chain_assignment as (
    -- Get chain metadata from dimension table (source of truth)
    select
        artemis_chain_id,
        chain,
        vm_type  -- Chain-defined attribute from dimension table
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ethereum'
        and is_current = true
)

select
    -- Keep same schema as regular transactions, only perform renames (maintain column order from CSV) 
        block_number,
        '2015-07-29'::timestamp_ntz as block_timestamp,  -- Genesis date (matches legacy)
        '2015-07-29'::date as block_date,  -- OPTIMIZATION: Add block_date early for clustering and optimized joins
        tx_hash as transaction_hash,  -- Standardized naming: transaction_hash (matches events model)
        -- Address normalization (matches legacy: lower())
        lower(from_address) as from_address,
        lower(to_address) as to_address,
        null as origin_function_signature,  -- Genesis has no function signatures
        -- Schema alignment: match regular transactions structure (100% aligned for UNION ALL)
        value_raw::float as value,  -- Rename value_raw to value for schema consistency
        value_raw::float as value_precise_raw,  -- Genesis uses same value for precise fields
        value_raw::float as value_precise,  -- Genesis uses same value for precise fields
        null as tx_fee,  -- Genesis transactions had no fees
        null as tx_fee_precise,  -- Genesis transactions had no fees
        true as tx_succeeded,  -- Genesis transactions all succeeded (historical fix)
        null as tx_type,  -- Legacy transactions only
        nonce,
        row_number() over (order by to_address) as transaction_index,  -- Standardized naming: transaction_index (matches events model)
        null as input_data,  -- Genesis has no input data
        gas_price,
        null as effective_gas_price,  -- EIP-1559 not active
        gas_used,
        gas_limit,
        null as cumulative_gas_used,  -- Not available for genesis
        null as max_fee_per_gas,  -- EIP-1559 not active
        null as max_priority_fee_per_gas,  -- EIP-1559 not active
        null::variant as blob_versioned_hashes,  -- EIP-4844 not active (cast to VARIANT to match regular transactions)
        null as max_fee_per_blob_gas,  -- EIP-4844 not active
        null as blob_gas_used,  -- EIP-4844 not active
        null as blob_gas_price,  -- EIP-4844 not active
        null as y_parity,  -- Legacy transactions only
        null::variant as access_list,  -- EIP-2930 not active (cast to VARIANT to match regular transactions)
        null::variant as authorization_list,  -- EIP-7702 not active (cast to VARIANT to match regular transactions)
        null as r,  -- Signature components not in genesis (aligned position with regular transactions)
        null as s,
        null as v,
        null as fact_transactions_id,  -- Genesis doesn't have fact_transactions_id
        -- Fallback price injection (for genesis period where no market data exists)
        0.31 as fallback_price,  -- Injected fallback price - preserved via COALESCE when CoinGecko pricing applied
        null::float as l1_fee,  -- L1 chains don't have L1 fees (NULL for L1)
        null::variant as l1_transaction_metadata,  -- L1 chains don't have L1 metadata (NULL for L1)
        -- Chain metadata from dimension table (source of truth)
        c.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships (primary identifier)
        c.chain,  -- Chain name for filtering
        c.vm_type,  -- Chain-defined VM type (evm, movevm, hypercore, etc.)
        -- Metadata (for consistency with other Bronze models)
        'genesis_parquet' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at,
        -- Row hash for incremental efficiency (exclude metadata columns and unique key)
        --
        -- EXCLUDED (immutable blockchain data - never changes once transaction is confirmed):
        --   - block_number (immutable - part of unique key context)
        --   - block_timestamp (immutable - genesis date fixed at '2015-07-29')
        --   - transaction_hash (unique key)
        --   - transaction_index (immutable - position in genesis block)
        --   - tx_succeeded (immutable - genesis transactions all succeeded)
        --   - nonce (immutable - once transaction is confirmed, nonce is fixed)
        --   - tx_type (immutable - genesis transactions are legacy type)
        --
        -- EXCLUDED (metadata/tracking columns):
        --   - ingested_at, updated_at, source_system, source_row_hash
        --   - fact_transactions_id (source system internal ID)
        --   - block_date (computed from block_timestamp)
        --   - value, value_precise (computed/derived from value_raw)
        --   - fallback_price (injected pricing, not part of transaction content)
        --
        -- INCLUDED (mutable/correctable content fields):
        --   - from_address, to_address (transaction addresses - could be corrected if misidentified)
        --   - value_raw (source of truth for value - could be corrected)
        --   - gas_used, gas_limit (gas calculations - could be corrected if gas calculations were wrong)
        --   - gas_price (gas pricing - could be corrected)
        --
        -- Note: Genesis transactions have fewer fields than regular transactions (no EIP-1559, EIP-2930, etc.)
        -- Best Practice: Hash only fields that CAN change and represent actual transaction content.
        -- Immutable fields add noise without value since they never change for a given transaction_hash.
        -- NOTE: Uses normalize_numeric_for_hash for FLOAT columns to prevent spurious hash changes
        -- from floating-point precision issues. See: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md
        md5(concat_ws('|',
            coalesce(lower(from_address), ''),
            coalesce(lower(to_address), ''),
            {{ normalize_numeric_for_hash('value_raw', precision=18) }},  -- ETH value (native token units)
            coalesce(gas_used::varchar, ''),  -- INTEGER - gas units
            coalesce(gas_limit::varchar, ''),  -- INTEGER - gas units
            {{ normalize_numeric_for_hash('gas_price', precision=0) }}  -- Wei (integer units)
        )) as source_row_hash
-- Reference: flipside/raw/raw_ethereum_genesis_transactions.sql
-- Genesis transactions are static, so incremental filter is in raw_genesis CTE
-- Hash-based filter below handles change detection
from raw_genesis
cross join chain_assignment c
where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh

