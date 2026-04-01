{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["block_number", "transaction_index", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "transaction_index", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_2XL')],
    database="GOLD",
    schema="PROVENANCE"
) }}

with silver_events as (
    select * from {{ ref("silver_provenance_events") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    {{ gold_columns('cosmos', 'events') }}
from silver_events
where {{ build_hash_based_filter(
    ['block_number', 'transaction_index', 'event_index'],
    'source_row_hash', this, 'block_date', lookback_days
) }}
