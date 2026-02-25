{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="ETHEREUM",
    group="ethereum"
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Column schema: gold_columns('evm', 'blocks') — 26 columns
-- Builder enrichment included (added in Bronze, flows through all layers)

with bronze_blocks as (
    select * from {{ ref("bronze_ethereum_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'blocks') }}
from bronze_blocks
where {{ build_hash_based_filter('block_number', hash_column='source_row_hash', lookback_days=lookback_days) }}
