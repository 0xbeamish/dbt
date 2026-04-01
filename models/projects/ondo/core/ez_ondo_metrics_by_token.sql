{{
    config(
        materialized='table',
        database='ondo',
        schema='core',
        snowflake_warehouse='ONDO',
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production'],
        alias='ez_metrics_by_token',
    )
}}

WITH tvl AS (
    SELECT 
        date 
        , LOWER(symbol) AS token
        , SUM(rwa_supply_usd) AS rwa_supply_usd
    FROM {{ ref("agg_rwa_by_product_and_chain") }}
    WHERE product_type = 'Stock'
        AND issuer_id = 'ondo'
    GROUP BY 1, 2
)

, fundamentals AS (
    SELECT 
        DATE_TRUNC(DAY, block_timestamp) AS date 
        , LOWER(symbol) AS token
        , SUM(volume_usd) AS spot_volume 
        , COUNT(DISTINCT(execution_id)) AS spot_txns
        , COUNT(DISTINCT(origin_from_address)) AS spot_dau
    FROM {{ ref("fact_ondo_gm_stock_trades") }}
    GROUP BY 1, 2 
)
,  unique_holders as (
    select
        date,
        LOWER(token) AS token,
        sum(gm_token_holder) as token_holder_count
    from {{ ref("fact_ondo_gm_token_holders") }}
    group by 1, 2
)
, gm_token_supply_data AS (
    select
        date
        , LOWER(token) AS token
        , sum(net_supply_change_native) as net_supply_change_native
        , sum(net_supply_change) as net_supply_change 
        , sum(net_shares_tokenized) as net_shares_tokenized
    from {{ ref("fact_ondo_mints_burns") }}
    group by 1, 2
)
, arbitrage_opportunity as (
    select
        date
        , LOWER(token) AS token
        , avg(arbitrage_opportunity) as arbitrage_opportunity
    from {{ ref("fact_ondo_arbitrage_opportunity") }}
    group by 1, 2
)
, lending_supply as (
    select
        date
        , LOWER(token) AS token
        , sum(balance) as lending_supply
    from {{ ref("fact_ondo_lending_supply") }}
    group by 1, 2
)
, date_token_spine AS (
    SELECT 
        date,
        token
    FROM {{ ref("dim_date_spine") }}
    CROSS JOIN (SELECT DISTINCT token FROM tvl)
    WHERE date >= (SELECT MIN(date) FROM tvl)
    AND date < to_date(sysdate())
)
, dex_to_equity_volume_ratio as (
    with stock_trades as (
        select 
            date(block_timestamp) as date
            , LOWER(symbol) AS token 
            , sum(quantity) as quantity
        from {{ ref("fact_ondo_gm_stock_trades") }}
        group by 1, 2
    )
    select
        dts.date
        , LOWER(dts.token) AS token
        , SUM(st.quantity) / NULLIF(SUM(md.underlying_volume), 0) AS dex_to_equity_volume_ratio
    from date_token_spine dts  
    left join stock_trades st on dts.date = st.date and LOWER(dts.token) = LOWER(st.token)
    left join {{ ref("fact_ondo_gm_market_data") }} md on dts.date = DATE(md.timestamp) and LOWER(dts.token) = LOWER(md.symbol)
    group by 1, 2
)
SELECT 
    dts.date 
    , dts.token
    , COALESCE(t.rwa_supply_usd, 0) AS tokenized_market_cap
    , COALESCE(t.rwa_supply_usd - LAG(t.rwa_supply_usd) OVER (PARTITION BY dts.token ORDER BY dts.date), 0) AS tokenized_market_cap_change
    , COALESCE(f.spot_volume, 0) AS tokenized_shares_trading_volume
    , COALESCE(uh.token_holder_count, 0) AS token_holder_count --check dimension type
    , COALESCE(dv.dex_to_equity_volume_ratio, 0) AS dex_to_equity_volume_ratio
    , COALESCE(nf.net_supply_change_native, 0) AS net_shares_added
    , COALESCE(nf.net_supply_change, 0) AS net_tokenization
    , COALESCE(nf.net_shares_tokenized, 0) AS net_shares_tokenized
    , COALESCE(ao.arbitrage_opportunity, 0) AS avg_tokenization_parity_gap
    , COALESCE(k.lending_supply, 0) AS lending_supply
FROM date_token_spine dts
LEFT JOIN tvl t
    ON dts.date = t.date
    AND dts.token = t.token
LEFT JOIN fundamentals f
    ON dts.date = f.date
    AND dts.token = f.token
LEFT JOIN unique_holders uh
    ON dts.date = uh.date
    AND dts.token = uh.token
LEFT JOIN dex_to_equity_volume_ratio dv
    ON dts.date = dv.date
    AND dts.token = dv.token
LEFT JOIN gm_token_supply_data nf
    ON dts.date = nf.date
    AND dts.token = nf.token
LEFT JOIN arbitrage_opportunity ao
    ON dts.date = ao.date
    AND dts.token = ao.token
LEFT JOIN lending_supply k
    ON dts.date = k.date
    AND dts.token = k.token
WHERE {{ filter_null_metrics(['t', 'f', 'uh', 'dv', 'nf', 'ao', 'k']) }}