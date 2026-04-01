{{
    config(
        materialized="incremental",
        snowflake_warehouse="AEVO",
        database="aevo",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    trading_volume_data as (
        select date, sum(trading_volume) as trading_volume
        from {{ ref("fact_aevo_trading_volume") }}
        group by date
    ),
    price as ({{ get_coingecko_metrics("aevo-exchange") }}),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'trading_volume_data',
                'price'
            ]
        ) }}
    )
select
    date_spine.date
    , 'aevo' as artemis_id

    --Market Data
    , price.price
    , price.market_cap as market_cap
    , price.fdmc
    , price.token_volume

    --Usage Data
    , trading_volume_data.trading_volume as perp_volume

    --Token Turnover/Other Data
    , price.token_turnover_circulating
    , price.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join trading_volume_data using (date)
left join price using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())
