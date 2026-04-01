{{
    config(
        materialized="incremental",
        snowflake_warehouse="APEX",
        database="apex",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    trading_volume_data as (
        select date, coalesce(sum(trading_volume), 0) as trading_volume
        from {{ ref("fact_apex_trading_volume") }}
        group by date
    ),
    open_interest_data as (
        select date, sum(open_interest) as open_interest
        from {{ ref("fact_apex_oi") }}
        group by date
    ),
    market_metrics as ({{ get_coingecko_metrics("apex-token-2") }}),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'trading_volume_data',
                'open_interest_data',
                'market_metrics'
            ]
        ) }}
    )
select
    date_spine.date
    , 'apex' as artemis_id
    , 'DeFi' as category

    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , trading_volume_data.trading_volume as perp_volume
    , open_interest_data.open_interest as open_interest

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join trading_volume_data using (date)
left join market_metrics using (date)
left join open_interest_data using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())
