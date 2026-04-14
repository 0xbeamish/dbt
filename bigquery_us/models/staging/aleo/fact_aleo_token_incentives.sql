{{ config(
    materialized = "incremental",
    unique_key = "date"
) }}

{% set max_date = get_max_timestamp(this, 'date') %}

SELECT
    DATE(block_timestamp) AS date
    , SUM((COALESCE(block_reward, 0) + COALESCE(puzzle_reward, 0)) / 1e6) AS token_incentives_native
FROM {{ source("ALEO_BIGQUERY", "BLOCK") }}
WHERE 1=1 
    {% if is_incremental() %}
        AND DATE(block_timestamp) > DATE('{{ max_date }}')
    {% endif %}
GROUP BY 1