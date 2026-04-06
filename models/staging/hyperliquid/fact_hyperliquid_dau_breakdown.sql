{{
    config(
        materialized="table",
        snowflake_warehouse="HYPERLIQUID",
    )
}}

{% set hip3_filter %}
    base_asset ILIKE '%xyz%' OR base_asset ILIKE '%flx%' OR base_asset ILIKE '%vntl%'
    OR base_asset ILIKE '%hyna%' OR base_asset ILIKE '%km%' OR base_asset ILIKE '%cash%'
    OR base_asset ILIKE '%para%'
{% endset %}

WITH trades_classified AS (
    SELECT
        trade_timestamp::date AS date
        , from_address
        , CASE WHEN {{ hip3_filter }} THEN 1 ELSE 0 END AS is_hip3
    FROM {{ ref("fact_hyperliquid_perp_trades") }}
    WHERE
        direction IN (
            'Open Short'
            , 'Open Long'
            , 'Close Long'
            , 'Close Short'
            , 'Long > Short'
            , 'Short > Long'
        )
)

, per_address_per_day AS (
    SELECT
        date
        , from_address
        , max(is_hip3) AS traded_hip3
        , max(1 - is_hip3) AS traded_native
    FROM trades_classified
    GROUP BY 1, 2
)

SELECT
    date
    , count(*) AS total_dau
    , sum(CASE WHEN traded_hip3 = 0 THEN 1 ELSE 0 END) AS native_only_dau
    , sum(traded_hip3) AS hip3_dau
    , sum(CASE WHEN traded_hip3 = 1 AND traded_native = 1 THEN 1 ELSE 0 END)
        AS overlap_dau
FROM per_address_per_day
GROUP BY 1
