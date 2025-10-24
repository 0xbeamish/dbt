{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "token"],
        snowflake_warehouse="BACKED_FINANCE",
    )
}}

WITH 
    agg_dex_trades AS (
        SELECT
            date
            , x.symbol AS token 
            , dt.contract_address_a AS contract_address
            , SUM(dt.amount_a) AS dex_volumes
            , SUM(dt.amount_native_a) AS dex_volumes_native
        FROM {{ ref("fact_xstocks_dex_trades") }} dt
        INNER JOIN {{ ref("xstocks_tokens") }} x
            ON dt.contract_address_a = x.address
        {% if is_incremental() %}
            where dt.date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        GROUP BY 1, 2, 3

        UNION ALL 

        SELECT
            date
            , x.symbol AS token 
            , dt.contract_address_b AS contract_address
            , SUM(dt.amount_b) AS dex_volumes
            , SUM(dt.amount_native_b) AS dex_volumes_native
        FROM {{ ref("fact_xstocks_dex_trades") }} dt
        INNER JOIN {{ ref("xstocks_tokens") }} x
            ON dt.contract_address_b = x.address
        {% if is_incremental() %}
            where dt.date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        GROUP BY 1, 2, 3
    )
    , onchain_volumes AS (
        SELECT
            date
            , token 
            , SUM(dex_volumes) AS dex_volumes
            , SUM(dex_volumes_native) AS dex_volumes_native
        FROM agg_dex_trades
        GROUP BY 1, 2
    )
    , equity_volumes AS (
        SELECT 
            date
            , e.ticker
            , e.volume AS equity_volumes_native
            , e.volume * e.close AS equity_volumes
        FROM {{ref("fact_equities_price")}} e
        INNER JOIN {{ref("xstocks_tokens")}} x
            ON LOWER(e.ticker) = REGEXP_REPLACE(LOWER(x.symbol), 'x$', '')
    )
    , date_token_spine AS (
        SELECT
            date,
            t.symbol AS token 
        FROM {{ ref("dim_date_spine") }}
        CROSS JOIN (
            SELECT DISTINCT symbol
            FROM {{ ref("xstocks_tokens") }}
        ) AS t
        WHERE date >= (SELECT MIN(date) FROM onchain_volumes)
        AND date < TO_DATE(SYSDATE())
    )
SELECT 
    dts.date,
    dts.token,
    o.dex_volumes,
    o.dex_volumes_native,
    e.equity_volumes,
    e.equity_volumes_native
FROM date_token_spine dts
LEFT JOIN onchain_volumes o
    ON dts.date = o.date
   AND dts.token = o.token
LEFT JOIN equity_volumes e
    ON dts.date = e.date
   AND LOWER(REGEXP_REPLACE(dts.token, 'x$', '')) = LOWER(e.ticker)