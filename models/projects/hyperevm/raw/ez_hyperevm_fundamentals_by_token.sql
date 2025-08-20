{{
    config(
        materialized = 'incremental',
        unique_key = ['date', 'token'],
        incremental_strategy = 'merge',
        database="hyperevm",
        schema="raw",
        alias="ez_fundamentals_by_token",
        snowflake_warehouse="STABLECOIN_V2_LG_2",
    )
}}

SELECT 
    DATE_TRUNC(DAY, block_timestamp) AS date 
    , symbol AS token
    , SUM(transfer_volume) AS transfer_volume
    , COUNT(DISTINCT(from_address)) AS daily_active_addresses
FROM {{ ref('fact_hyperevm_stablecoin_transfers') }}
WHERE 1=1
    {% if is_incremental() %}
        AND block_timestamp >= (SELECT MAX(this.date) FROM {{ this }} as this)
    {% endif %}
GROUP BY 1, 2