{{
    config(
        materialized = 'incremental',
        unique_key = ['date', 'token'],
        incremental_strategy = 'merge',
        snowflake_warehouse='HYPERLIQUID'
    )
}}

SELECT 
    date 
    , fee_token AS token
    , SUM(fee) AS fees
FROM {{ ref('fact_hyperliquid_trades') }}
WHERE fee > 0
{% if is_incremental() %}
    AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
{% endif %}
GROUP BY 1, 2