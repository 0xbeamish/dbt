{{
    config(
        materialized="table",
        database="RESULTS",
        snowflake_warehouse="TRADFI",
        schema="EZ_METRICS_BY_DIMENSION",
        alias="ez_tradfi_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{# Per-(date, yfinance_symbol) TradFi futures detail.

   Pure tradfi: token = yfinance_symbol (the tradfi-native primary key).
   No coupling to any specific perp DEX — consumers map their own venue
   symbols to yfinance_symbol via venue-side mapping seeds (e.g.
   dim_tradexyz_tradfi_comp_mapping_seed for tradexyz):

       SELECT t.date,
              SUM(t.perp_volume) / NULLIF(SUM(f.futures_volume), 0)
                  AS daily_share
       FROM ez_tradexyz_metrics_by_token t
       JOIN dim_tradexyz_tradfi_comp_mapping_seed m
           ON t.token = m.xyz_symbol
       JOIN ez_tradfi_metrics_by_token f
           ON f.token = m.tradfi_yfinance_symbol AND f.date = t.date
       GROUP BY 1;

   Same shape works for any future Hyperliquid HyperCore / dydx / Aevo /
   Robinhood comp — they each carry their own mapping seed.
#}

SELECT
    date
    , yfinance_symbol AS token  -- tradfi-native PK
    , contract_name
    , underlying
    , exchange
    , asset_class
    , sub_class
    , contract_multiplier
    , close
    , volume_contracts
    , usd_notional AS futures_volume
FROM {{ ref('fact_tradfi_futures_daily') }}
WHERE usd_notional IS NOT NULL
