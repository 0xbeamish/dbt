{{ config(
    materialized = "incremental",
    unique_key = "date"
) }}

{% set max_date = get_max_timestamp(this, 'date') %}

WITH 
    private_txns AS (
        SELECT
            DATE(t.block_timestamp) AS date
            , t.program
            , t.transaction_id
            , t.id AS transition_id
        FROM {{ source("ALEO_BIGQUERY", "TRANSITION") }} t
        WHERE 1=1 
            AND t.function IN ('transfer_public_to_private', 'transfer_private_to_public', 'transfer_private')
            {% if is_incremental() %}
                AND DATE(t.block_timestamp) > DATE('{{ max_date }}')
            {% endif %}
    )
    , private_txn_volume AS (
        SELECT
            p.date
            , SUM(SAFE_CAST(REGEXP_REPLACE(i.value, r'u64$', '') AS FLOAT64) / 1e6) AS transfer_volume_native   
        FROM private_txns p 
        JOIN {{ source("ALEO_BIGQUERY", "INPUT") }} i
            ON LOWER(p.transaction_id) = LOWER(i.transaction_id) AND LOWER(p.transition_id) = LOWER(i.transition_id)
        WHERE ENDS_WITH(i.value, 'u64') AND LOWER(p.program) IN ('credits.aleo')
        GROUP BY 1
    )
    , private_txn_count AS (
        SELECT
            DATE(block_timestamp) AS date
            , COUNT(DISTINCT transaction_id) AS private_txns
        FROM {{ source("ALEO_BIGQUERY", "INPUT") }}
        WHERE 1=1
            AND type = 'private'
            {% if is_incremental() %}
                AND DATE(block_timestamp) > DATE('{{ max_date }}')
            {% endif %}
        GROUP BY 1
    )
SELECT 
    date
    , ptc.private_txns AS private_txns
    , ptv.transfer_volume_native AS private_transfer_volume_native
FROM private_txn_count ptc
FULL OUTER JOIN private_txn_volume ptv USING (date)