{{
    config(
        materialized="incremental",
        snowflake_warehouse="KALSHI",
        unique_key="date",
        incremental_strategy="merge"
    )
}}

WITH daily_fees AS (
    SELECT
        CAST(trade_timestamp AS DATE) AS date,
        SUM(
            CEIL(0.07 * num_contracts * price * (1 - price) * 100) / 100
            + CASE
                WHEN CAST(trade_timestamp AS DATE) >= '2025-04-01'
                THEN CEIL(0.0175 * num_contracts * price * (1 - price) * 100) / 100
                ELSE 0
              END
        ) AS gross_fees
    FROM {{ ref("fact_kalshi_trades") }}
    WHERE trade_timestamp IS NOT NULL
    {% if is_incremental() %}
    AND CAST(trade_timestamp AS DATE) >= (SELECT DATEADD('day', -3, MAX(date)) FROM {{ this }})
    {% endif %}
    GROUP BY 1
),

date_spine AS (
    {{ custom_date_spine(ctes_list=['daily_fees']) }}
)

SELECT
    ds.date,
    COALESCE(df.gross_fees, 0) AS fees
FROM date_spine ds
LEFT JOIN daily_fees df
    ON ds.date = df.date
