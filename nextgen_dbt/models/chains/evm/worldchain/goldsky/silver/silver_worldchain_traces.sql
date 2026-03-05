{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_LARGE', 'NEXTGEN_WORLDCHAIN_3XL')],
    snowflake_warehouse='NEXTGEN_WORLDCHAIN_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_WORLDCHAIN_MEDIUM', 'NEXTGEN_WORLDCHAIN_3XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="SILVER",
    schema="WORLDCHAIN",
    group="worldchain"
) }}

-- Silver layer: ACTIVE for Worldchain traces (exception to optimization pattern)
-- Goldsky does NOT provide tx_from/tx_to in traces (unlike Dune), so we join to transactions
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md


with bronze_traces as (
    -- Reference: goldsky/bronze/bronze_worldchain_traces.sql
    select * from {{ ref("bronze_worldchain_traces") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

bronze_transactions as (
    -- Reference: goldsky/bronze/bronze_worldchain_transactions.sql
    -- Filter transactions to same date range as traces for efficient join
    select * from {{ ref("bronze_worldchain_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
    -- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
),

traces_enriched as (
    -- Join to transactions to get tx_to_address and tx_from_address, then recompute hash
    -- Goldsky limitation: tx addresses not in traces, must join to transactions
    select
        t.block_number,
        t.block_timestamp,
        t.block_date,  -- OPTIMIZATION: Carried forward from Bronze for clustering and optimized joins
        t.transaction_hash,
        t.transaction_index,
        t.trace_index,
        t.from_address,
        t.to_address,
        t.input,
        t.output,
        t.type,
        t.identifier,
        t.sub_traces,
        t.value,
        t.value_precise_raw,
        t.value_precise,
        t.value_hex,
        t.gas,
        t.gas_used,
        lower(tx.from_address) as tx_from_address,  -- Transaction sender address (enriched from transactions)
        lower(tx.to_address) as tx_to_address,  -- Transaction recipient address (enriched from transactions)
        tx.origin_function_signature,  -- Enriched from transactions (left(input, 10))
        t.trace_succeeded,
        t.error_reason,
        t.revert_reason,
        tx.tx_succeeded,  -- Transaction success status (enriched from transactions)
        t.source_unique_id,
        t.additional_chain_metadata,
        t.artemis_chain_id,  -- Immutable Artemis chain ID for PK/FK relationships
        t.chain,  -- Chain name for filtering
        t.vm_type,  -- Chain-defined VM type from dimension table (evm, movevm, hypercore, etc.)
        t.source_system,
        t.ingested_at,
        md5(concat_ws('|',
            t.source_row_hash,  -- Existing Bronze hash
            coalesce(lower(tx.to_address), ''),
            coalesce(lower(tx.from_address), ''),
            coalesce(tx.origin_function_signature, ''),
            coalesce(tx.tx_succeeded::varchar, '')
        )) as source_row_hash,  -- Recomputed Silver hash including all enriched fields
        current_timestamp::timestamp_ntz as updated_at
    from bronze_traces t
    left join bronze_transactions tx
        on t.transaction_hash = tx.transaction_hash
        and t.block_number = tx.block_number
)

select * from traces_enriched
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
-- Returns hash check on incremental, 1=1 on --full-refresh
