{{ 
    config(
        materialized = 'table',
        snowflake_warehouse='HYPERLIQUID'
    )
}}

with distinct_tokens as (
    select distinct quote_asset as token
    from {{ ref('fact_hyperliquid_trades') }}
)

, date_spine AS (
    select 
        ds.date 
        , dt.token
    from {{ ref('dim_date_spine') }} ds
    cross join distinct_tokens dt 
    where ds.date >= '2023-06-13'
    and ds.date < to_date(sysdate())
    order by 1
)

, perp_balances_by_user AS (
    SELECT 
        date
        , quote_asset
        , from_address
        , margin_summary_account_value AS value -- this is the account's balance
    FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_perp_balances') }}
    WHERE quote_asset IN (SELECT token FROM distinct_tokens)
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, from_address, quote_asset ORDER BY timestamp DESC) = 1
)

, perp_aggregations AS (
    SELECT 
        date
        , quote_asset
        , AVG(value) AS avg_perp_balance
        , MEDIAN(value) AS median_perp_balance
    FROM perp_balances_by_user
    GROUP BY 1, 2
)

, spot_balances_by_user AS (
    SELECT 
        date
        , base_asset
        , from_address
        , total AS value
    FROM {{ source('PC_DBT_DB', 'fact_hyperliquid_spot_balances') }}
    WHERE base_asset IN (SELECT token FROM distinct_tokens)
    AND from_address != '0x200000000000000000000000000000000000010c' -- removing system address showing 184B
    QUALIFY ROW_NUMBER() OVER (PARTITION BY date, from_address, base_asset ORDER BY timestamp DESC) = 1
)

, spot_aggregations AS (
    SELECT 
        date
        , base_asset
        , AVG(value) AS avg_spot_balance
        , MEDIAN(value) AS median_spot_balance
    FROM spot_balances_by_user
    GROUP BY 1, 2
)

SELECT 
    ds.date
    , ds.token
    , perp_aggregations.avg_perp_balance
    , perp_aggregations.median_perp_balance
    , spot_aggregations.avg_spot_balance
    , spot_aggregations.median_spot_balance
FROM date_spine ds 
LEFT JOIN perp_aggregations
    ON ds.date = perp_aggregations.date
    AND ds.token = perp_aggregations.quote_asset
LEFT JOIN spot_aggregations 
    ON ds.date = spot_aggregations.date
    AND ds.token = spot_aggregations.base_asset