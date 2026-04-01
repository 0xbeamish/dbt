{{
    config(
        materialized = 'table',
        snowflake_warehouse = 'BACKED_FINANCE',
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        group="ez_metrics",
    )
}}

WITH
    tokenized_market_cap AS (
        SELECT
            date
            , LOWER(token) AS token
            , SUM(balance) AS tokenized_market_cap
        FROM {{ ref("fact_xstocks_balances") }}
        GROUP BY 1, 2
    )
    , unique_holders AS (
        SELECT
            date
            , LOWER(token) AS token
            , COUNT(DISTINCT owner) AS token_holder_count
        FROM {{ ref("fact_xstocks_unique_holders") }}
        GROUP BY 1, 2
    )
    , dex_volumes AS (
        SELECT
            date
            , LOWER(token) AS token
            , AVG(dex_volumes_native) / NULLIF(AVG(equity_volumes_native), 0) AS dex_to_equity_volume_ratio
            , SUM(dex_volumes) AS dex_volumes
        FROM {{ ref("fact_xstocks_agg_volumes") }}
        GROUP BY 1, 2
    )
    , net_flows AS (
        SELECT
            date
            , LOWER(token) AS token
            , SUM(mints - burns) AS net_supply_change
            , SUM(mints_native - burns_native) AS net_supply_change_native
        FROM {{ ref("fact_xstocks_net_flows") }}
        GROUP BY 1, 2
    )
    , arb_opportunities AS (
        SELECT
            date
            , LOWER(token) AS token
            , AVG(tokenized_close - equity_close) AS arbitrage_opportunity
        FROM {{ ref("fact_xstocks_arbitrage_metrics") }}
        GROUP BY 1, 2
    )
    , kamino_tvl AS (
        SELECT
            date
            , LOWER(token) AS token
            , SUM(balance_native) AS balance_native
            , SUM(balance) AS balance
        FROM {{ ref("fact_xstocks_kamino_tvl") }}
        GROUP BY 1, 2
    )
    , cex_aum AS (
        SELECT
            date
            , LOWER(symbol) AS token
            , SUM(aum) AS cex_aum
        FROM {{ ref("fact_xstocks_cex_aum") }}
        GROUP BY 1, 2
    )
    , defi_tvl AS (
        SELECT
            date
            , LOWER(symbol) AS token
            , SUM(tvl) AS defi_tvl
        FROM {{ ref("fact_xstocks_defi_tvl") }}
        GROUP BY 1, 2
    )
    , onchain_volume AS (
        SELECT
            date
            , LOWER(symbol) AS token
            , SUM(transfer_volume_usd) AS onchain_transfer_volume
            , SUM(num_transfers) AS num_transfers
        FROM {{ ref("fact_xstocks_onchain_volume") }}
        GROUP BY 1, 2
    )
    , date_ticker_spine AS (
        SELECT
            date,
            LOWER(token) AS token
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (
            SELECT DISTINCT LOWER(token) AS token
            FROM (
                SELECT LOWER(token) AS token FROM tokenized_market_cap
                UNION
                SELECT LOWER(token) AS token FROM unique_holders
                UNION
                SELECT LOWER(token) AS token FROM dex_volumes
                UNION
                SELECT LOWER(token) AS token FROM net_flows
                UNION
                SELECT LOWER(token) AS token FROM arb_opportunities
                UNION
                SELECT LOWER(token) AS token FROM kamino_tvl
                UNION
                SELECT LOWER(token) AS token FROM cex_aum
                UNION
                SELECT LOWER(token) AS token FROM defi_tvl
                UNION
                SELECT LOWER(token) AS token FROM onchain_volume
            )
        )
        WHERE date >= (SELECT MIN(date) FROM net_flows)
        AND date < TO_DATE(SYSDATE())
    )
    , tokenized_market_cap_net_change AS (
        SELECT
            date
            , token
            , tokenized_market_cap - LAG(tokenized_market_cap) OVER (PARTITION BY token ORDER BY date) AS tokenized_market_cap_net_change
        FROM tokenized_market_cap
    )
SELECT
    dts.date
    , dts.token
    , tm.tokenized_market_cap
    , tmc.tokenized_market_cap_net_change
    , uh.token_holder_count
    , k.balance_native AS lending_supply_native
    , k.balance AS lending_supply
    , dv.dex_volumes AS tokenized_shares_trading_volume
    , dv.dex_to_equity_volume_ratio
    , nf.net_supply_change AS net_tokenization
    , nf.net_supply_change_native AS net_shares_added
    , ao.arbitrage_opportunity AS avg_tokenization_parity_gap
    , ca.cex_aum
    , dt.defi_tvl
    , ov.onchain_transfer_volume
    , ov.num_transfers
FROM date_ticker_spine dts
LEFT JOIN tokenized_market_cap tm ON dts.date = tm.date AND dts.token = tm.token
LEFT JOIN tokenized_market_cap_net_change tmc ON dts.date = tmc.date AND dts.token = tmc.token
LEFT JOIN unique_holders uh ON dts.date = uh.date AND dts.token = uh.token
LEFT JOIN kamino_tvl k ON dts.date = k.date AND dts.token = k.token
LEFT JOIN dex_volumes dv ON dts.date = dv.date AND dts.token = dv.token
LEFT JOIN net_flows nf ON dts.date = nf.date AND dts.token = nf.token
LEFT JOIN arb_opportunities ao ON dts.date = ao.date AND dts.token = ao.token
LEFT JOIN cex_aum ca ON dts.date = ca.date AND dts.token = ca.token
LEFT JOIN defi_tvl dt ON dts.date = dt.date AND dts.token = dt.token
LEFT JOIN onchain_volume ov ON dts.date = ov.date AND dts.token = ov.token
WHERE dts.token IS NOT NULL
    AND {{ filter_null_metrics(['tm', 'tmc', 'uh', 'k', 'dv', 'nf', 'ao', 'ca', 'dt', 'ov']) }}
