{{
    config(
        materialized='incremental',
        snowflake_warehouse='BITGET',
        database='BITGET',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with price as (
    {{ get_coingecko_metrics("bitget-token") }}
), revenue_data as (
    select 
        date,
        burns_native,
        revenue
    from {{ref("fact_bitget_burns")}}
),
supply_data as (
    select
        date,
        max_supply,
        total_supply,
        issued_supply,
        float_supply,
        cumulative_burn
    from {{ref("fact_bitget_supply")}}
)
, cex_metrics as (
    {{ get_cex_metrics("bitget") }}
)
, spot_txns as (
    {{ get_cex_spot_trades("bitget") }}
)
, perp_metrics as (
    {{ get_cex_futures_metrics("bitget") }}
)
, oi_metrics as (
    {{ get_cex_futures_oi_metrics("bitget") }}
)
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'price',
            'revenue_data',
            'supply_data',
            'cex_metrics',
            'spot_txns',
            'perp_metrics',
            'oi_metrics'
        ]
    ) }}
)
select
    date_spine.date
    -- price data
    , price.price
    , price.market_cap
    , price.fdmc
    , price.token_volume
    --revenue data
    ,coalesce(burns_native, 0) as burns_native
    -- supply data
    ,supply_data.max_supply as max_supply_native
    , supply_data.total_supply as total_supply_native
    , supply_data.cumulative_burn as total_burned_native
    , supply_data.issued_supply as outstanding_supply_native
    , supply_data.float_supply as circulating_supply_native

    -- CEX Metrics
    , cex_metrics.spot_volume
    , spot_txns.trade_count as spot_txns
    , perp_metrics.perp_volume
    , oi_metrics.open_interest

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join price using (date)
left join revenue_data using (date)
left join supply_data using (date)
left join cex_metrics using (date)
left join spot_txns using (date)
left join perp_metrics using (date)
left join oi_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date > TO_DATE('2024-06-30','YYYY-MM-DD')
and date_spine.date < TO_DATE(SYSDATE())