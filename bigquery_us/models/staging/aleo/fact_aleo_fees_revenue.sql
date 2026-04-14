{{ config(
    materialized = "incremental",
    unique_key = "date"
) }}

{% set max_date = get_max_timestamp(this, 'date') %}

SELECT
    DATE(block_timestamp) AS date
    , SUM(COALESCE(base_fee_amount, 0) / 1e6) AS base_fees_native
    , SUM(COALESCE(priority_fee_amount, 0) / 1e6) AS priority_fees_native
    , SUM((COALESCE(base_fee_amount, 0) + COALESCE(priority_fee_amount, 0)) / 1e6) AS fees_native
FROM {{ source("ALEO_BIGQUERY", "TRANSACTION") }}
WHERE 1=1 
    {% if is_incremental() %}
        AND DATE(block_timestamp) > DATE('{{ max_date }}')
    {% endif %}
GROUP BY 1