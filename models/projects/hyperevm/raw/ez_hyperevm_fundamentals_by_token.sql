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

WITH daa_and_transfer_volume AS (
    SELECT 
        DATE_TRUNC(DAY, block_timestamp) AS date 
        , symbol AS token
        , SUM(transfer_volume) AS transfer_volume
    FROM {{ ref('fact_hyperevm_stablecoin_transfers') }}
    WHERE 1=1
        {% if is_incremental() %}
            AND block_timestamp >= (SELECT MAX(this.date) FROM {{ this }} as this)
        {% endif %}
    GROUP BY 1, 2
)

, token_holders AS (
    SELECT 
        date 
        , symbol 
        , COUNT(DISTINCT(address)) AS holder_dau
        , AVG(stablecoin_supply) AS avg_spot_balance 
        , MEDIAN(stablecoin_supply) AS median_spot_balance
    FROM {{ ref('ez_hyperevm_stablecoin_metrics_by_address_with_labels') }}
    WHERE is_wallet = 1
        AND stablecoin_supply > 0
        {% if is_incremental() %}
            AND date >= (SELECT MAX(this.date) FROM {{ this }} as this)
        {% endif %}
    GROUP BY 1, 2
)

SELECT 
    dtv.date 
    , dtv.token 
    , dtv.transfer_volume
    , dau.stablecoin_dau
    , th.holder_dau
    , th.avg_spot_balance
    , th.median_spot_balance
FROM daa_and_transfer_volume AS dtv
LEFT JOIN token_holders AS th
    ON dtv.date = th.date
    AND dtv.token = th.symbol
LEFT JOIN {{ ref('fact_hyperevm_daily_active_users') }} AS dau
    ON dtv.date = dau.date
    AND dtv.token = dau.token
WHERE dtv.date < to_date(sysdate())
ORDER BY 1 DESC