{{
    config(
        materialized='incremental',
        snowflake_warehouse='STELLASWAP',
        database='STELLASWAP',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with stellaswap_tvl as (
    {{ get_defillama_protocol_tvl('stellaswap') }}
)
, stellaswap_market_data as (
    {{ get_coingecko_metrics('stellaswap') }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'stellaswap_tvl',
            'stellaswap_market_data'
        ]
    ) }}
)

select
    date_spine.date
    , 'stellaswap' as artemis_id
    , 'Defillama' as source

    -- Standardized Metrics
    , stellaswap_market_data.price
    , stellaswap_market_data.token_volume
    , stellaswap_market_data.market_cap
    , stellaswap_market_data.fdmc

    -- Usage Metrics
    , stellaswap_tvl.tvl

    -- Other Metrics
    , stellaswap_market_data.token_turnover_circulating
    , stellaswap_market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join stellaswap_tvl using (date)
left join stellaswap_market_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())