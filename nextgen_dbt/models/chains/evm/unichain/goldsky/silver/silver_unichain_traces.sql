{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_UNICHAIN_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_UNICHAIN_MEDIUM', 'NEXTGEN_UNICHAIN_2XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="SILVER",
    schema="UNICHAIN",
    group="unichain"
) }}

-- Silver layer: ACTIVE for Unichain traces
-- Goldsky does NOT provide tx_from/tx_to in traces, so we join to transactions


with bronze_traces as (
    select * from {{ ref("bronze_unichain_traces") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

bronze_transactions as (
    select * from {{ ref("bronze_unichain_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

traces_enriched as (
    select
        t.block_number,
        t.block_timestamp,
        t.block_date,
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
        lower(tx.from_address) as tx_from_address,
        lower(tx.to_address) as tx_to_address,
        tx.origin_function_signature,
        t.trace_succeeded,
        t.error_reason,
        t.revert_reason,
        tx.tx_succeeded,
        t.source_unique_id,
        t.additional_chain_metadata,
        t.artemis_chain_id,
        t.chain,
        t.vm_type,
        t.source_system,
        t.ingested_at,
        md5(concat_ws('|',
            t.source_row_hash,
            coalesce(lower(tx.to_address), ''),
            coalesce(lower(tx.from_address), ''),
            coalesce(tx.origin_function_signature, ''),
            coalesce(tx.tx_succeeded::varchar, '')
        )) as source_row_hash,
        current_timestamp::timestamp_ntz as updated_at
    from bronze_traces t
    left join bronze_transactions tx
        on t.transaction_hash = tx.transaction_hash
        and t.block_number = tx.block_number
)

select * from traces_enriched
where {{ build_hash_based_filter(['transaction_hash', 'trace_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
