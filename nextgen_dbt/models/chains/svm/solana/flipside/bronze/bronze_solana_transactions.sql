{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_SOLANA_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SOLANA_XL', 'NEXTGEN_SOLANA_2XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_solana_transactions", false),
    database="BRONZE",
    schema="SOLANA",
    group="solana"
) }}

{# Bronze layer: All Solana transactions — no filter (needed for fundamentals).
   Largest Bronze table by volume. XL incremental / 2XL full refresh.
   For current row-count baselines and warehouse sizing recommendations
   across the chain fleet, see
   nextgen_dbt/documentation/overview/CHAIN_FACT_TABLE_DIRECTORY.md. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'solana'
        and is_current = true
),

raw_txns as (
    select * from {{ ref("raw_solana_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_timestamp::date as block_date,
    r.block_id as block_number,
    r.tx_id as transaction_hash,
    r.signers,
    (r.fee / 1e9)::float as fee,
    r.succeeded,
    r.units_consumed,
    r.units_limit,
    r.tx_size,
    r.tx_index as transaction_index,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    r.fact_transactions_id as source_unique_id,
    object_construct(
        'transaction_index', r.tx_index
    )::variant as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.signers::varchar, ''),
        coalesce(r.fee::varchar, ''),
        coalesce(r.succeeded::varchar, ''),
        coalesce(r.units_consumed::varchar, ''),
        coalesce(r.units_limit::varchar, ''),
        coalesce(r.tx_size::varchar, ''),
        coalesce(r.tx_index::varchar, '')
    )) as source_row_hash,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_txns r
cross join chain_assignment c
