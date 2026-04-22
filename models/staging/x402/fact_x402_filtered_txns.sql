{{
    config(
        materialized='incremental',
        incremental_strategy='merge',
        unique_key=['tx_hash', 'chain'],
        snowflake_warehouse='X402',
        cluster_by=['date', 'chain'],
        on_schema_change='append_new_columns',
    )
}}

{# Per-transaction amount cap applied before ez-layer aggregation.
   Raw data is preserved in fact_x402_all_txns for auditing. #}

SELECT *
FROM {{ ref('fact_x402_all_txns') }}
WHERE amount_usd <= 100
{% if is_incremental() %}
    AND date >= (SELECT MAX(date) - INTERVAL '3 days' FROM {{ this }})
{% endif %}
