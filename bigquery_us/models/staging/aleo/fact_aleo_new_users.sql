{{ config(
    materialized = "incremental",
    unique_key = "user_address"
) }}

{% set max_date = get_max_timestamp(this, 'first_seen_date') %}

WITH 
    new_txns AS (
        SELECT
            LOWER(fee_payor_address) AS user_address,
            DATE(block_timestamp) AS activity_date
        FROM {{ source("ALEO_BIGQUERY", "TRANSACTION") }}
        WHERE status = 'accepted'
        {% if is_incremental() %}
            AND DATE(block_timestamp) > DATE('{{ max_date }}')
        {% endif %}
    )
    , new_users AS (
        SELECT
            user_address,
            MIN(activity_date) AS first_seen_date
        FROM new_txns
        WHERE user_address IS NOT NULL
        GROUP BY 1
    )
SELECT n.*
FROM new_users n
WHERE 1=1
    {% if is_incremental() %}
        AND NOT EXISTS (
            SELECT 1
            FROM {{ this }} e
            WHERE e.user_address = n.user_address
        )
    {% endif %}