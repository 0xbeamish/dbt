{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_date",
    full_refresh=var("allow_full_refresh_chains", false),
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ZKSYNC_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ZKSYNC_SMALL', 'NEXTGEN_ZKSYNC_XL')],
    database="GOLD",
    schema="ZKSYNC",
    group="zksync"
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Column schema: gold_columns('evm', 'blocks') — 26 columns

with bronze_blocks as (
    select * from {{ ref("bronze_zksync_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'blocks') }}
from bronze_blocks
