{{
    config(
        materialized="table",
        snowflake_warehouse="LIGHTER",
    )
}}

SELECT
    date::DATE AS date,
    SUM(CASE WHEN kind = 'maker_fee' THEN value END) AS maker_fee,
    SUM(CASE WHEN kind = 'taker_fee' THEN value END) AS taker_fee,
    SUM(CASE WHEN kind = 'liquidation_fee' THEN value END) AS liquidation_fee,
    SUM(CASE WHEN kind = 'transfer_fee' THEN value END) AS transfer_fee,
    SUM(CASE WHEN kind = 'withdraw_fee' THEN value END) AS withdraw_fee,
    COALESCE(SUM(value), 0) AS total_fees
FROM {{ source("PROD_LANDING", "raw_lighter_revenue") }}
GROUP BY 1