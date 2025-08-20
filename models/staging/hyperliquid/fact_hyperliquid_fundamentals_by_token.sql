{{
    config(
        materialized = 'incremental',
        incremental_strategy = 'merge',
        unique_key = ['date'],
    )
}}

SELECT 
    DATE
    , quote_asset AS token
    , COUNT(DISTINCT(from_address)) AS daily_active_addresses
    , SUM(size * price) AS volume
FROM {{ ref('fact_hyperliquid_trades') }}
WHERE 1=1 
{% if is_incremental() %}
    AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
{% endif %}
GROUP BY 1, 2