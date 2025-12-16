{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
        database="hyperliquid",
        schema="core",
        alias="ez_metrics_by_symbol",
        tags=["ez_metrics"],
    )
}}

with tradexyz_markets as (
    select
        date
        , case when symbol = 'XYZ100' then 'NASDAQ 100' else symbol end as symbol
        , perp_txns
        , perp_dau
        , perp_fees
        , perp_volume
        , open_interest
    from {{ ref('fact_tradexyz_metrics') }}
)
, felix_markets as (
    select
        date
        , symbol
        , perp_txns
        , perp_dau
        , perp_fees
        , perp_volume
        , open_interest
    from {{ ref('fact_felix_metrics') }}
)
, ventuals_markets as (
    select
        date
        , symbol
        , perp_txns
        , perp_dau
        , perp_fees
        , perp_volume
        , open_interest
    from {{ ref('fact_ventuals_metrics') }}
)
, hyena_markets as (
    select
        date
        , symbol
        , perp_txns
        , perp_dau
        , perp_fees
        , perp_volume
        , open_interest
    from {{ ref('fact_hyena_metrics') }}
)
select
    date
    , symbol
    , perp_txns
    , perp_dau
    , perp_fees
    , perp_volume
    , open_interest
from tradexyz_markets
left join felix_markets using (date, symbol)
left join ventuals_markets using (date, symbol)
left join hyena_markets using (date, symbol)
