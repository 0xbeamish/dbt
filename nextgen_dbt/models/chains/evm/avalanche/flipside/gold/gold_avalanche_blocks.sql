{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_AVALANCHE_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_AVALANCHE_SMALL', 'NEXTGEN_AVALANCHE_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="GOLD",
    schema="AVALANCHE",
    group="avalanche"
) }}

-- Gold layer: Production-grade blocks (incremental, direct from Bronze)
-- Column schema: gold_columns('evm', 'blocks') — 26 columns
-- Avalanche-specific: Includes total_difficulty, C-Chain data via additional_chain_metadata in Bronze

with bronze_blocks as (
    select * from {{ ref("bronze_avalanche_blocks") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    {{ gold_columns('evm', 'blocks') }}
from bronze_blocks
