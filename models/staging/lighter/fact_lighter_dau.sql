{{
    config(
        materialized="table",
        snowflake_warehouse="LIGHTER",
    )
}}

SELECT
    date::DATE AS date,
    SUM(value) AS perp_dau
FROM {{ source("PROD_LANDING", "raw_lighter_dau") }}
WHERE kind = 'active_account_count'
GROUP BY 1
