{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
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
