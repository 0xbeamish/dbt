{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key=["block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="GOLD",
    schema="APTOS"
) }}

with bronze_blocks as (
    select * from {{ ref("bronze_aptos_blocks") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

select
    {{ gold_columns('movevm', 'blocks') }}
from bronze_blocks
