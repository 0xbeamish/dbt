{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_token",
        tags=["ez_metrics"],
    )
}}

with
    perp_volume_data as (
        select date, trading_volume as perp_volume, token
        from {{ ref("fact_hyperliquid_trading_volume") }}
    )
    , open_interest_data as (
        select date, open_interest, token
        from {{ ref("fact_hyperliquid_open_interest") }}
    )
    , daily_transactions_data as (
        select date, trades, token
        from {{ ref("fact_hyperliquid_daily_transactions") }}
    )
    , unique_traders_data as (
        select date, total_unique_traders, token
        from {{ ref("fact_hyperliquid_unique_traders") }}
    )

select
    unique_traders_data.date
    , 'hyperliquid' as artemis_id
    , coalesce(perp_volume_data.token, open_interest_data.token, daily_transactions_data.token, unique_traders_data.token) as token

    -- Usage data
    , unique_traders_data.total_unique_traders as perp_dau
    , daily_transactions_data.trades as perp_txns
    , perp_volume_data.perp_volume as perp_volume

    -- Bespoke Metrics
    , open_interest_data.open_interest
    
from unique_traders_data
left join perp_volume_data using (date, token)
left join open_interest_data using (date, token)
left join daily_transactions_data using (date, token)