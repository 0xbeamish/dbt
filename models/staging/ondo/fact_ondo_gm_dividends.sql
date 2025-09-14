{{ 
    config(
        materialized="incremental",
        incremental_strategy="merge",
        snowflake_warehouse="ONDO",
        unique_key=["ticker", "dividend_yield", "last_cash_amount", "last_payment_date", "payout_frequency"],
        merge_exclude_columns=["timestamp"]
    )
}}

SELECT
    sj.value:"ticker"::VARCHAR AS ticker
    , sj.value:"dividendYield"::FLOAT AS dividend_yield
    , sj.value:"lastCashAmount"::FLOAT AS last_cash_amount
    , TRY_CAST(sj.value:"lastPaymentDate"::VARCHAR AS DATE) AS last_payment_date
    , sj.value:"payoutFrequency"::VARCHAR AS payout_frequency
    , MAX(TO_TIMESTAMP_NTZ(sj.value:"timestamp"::VARCHAR)) AS timestamp
FROM {{ source("PROD_LANDING", "raw_ondo_gm_dividends") }} d,
LATERAL FLATTEN(input => d.source_json) sj
WHERE 1=1
{% if is_incremental() %}
    AND TO_TIMESTAMP_NTZ(sj.value:"timestamp"::VARCHAR) > (SELECT MAX(this.timestamp) FROM {{ this }} as this)
{% endif %}
GROUP BY 1, 2, 3, 4, 5