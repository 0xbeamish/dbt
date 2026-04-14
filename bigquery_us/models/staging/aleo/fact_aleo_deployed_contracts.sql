{{ config(
    materialized = "incremental",
    unique_key = "date"
) }}

{% set max_date = get_max_timestamp(this, 'date') %}

SELECT
    DATE(deploy_at_time) AS date
    , id AS program_id
FROM {{ source("ALEO_BIGQUERY", "PROGRAM") }}
WHERE 1=1
    AND deploy_at_time IS NOT NULL
    {% if is_incremental() %}
        AND DATE(deploy_at_time) > DATE('{{ max_date }}')
    {% endif %}
QUALIFY ROW_NUMBER() OVER (PARTITION BY program_id ORDER BY deploy_at_time DESC) = 1
ORDER BY 1 DESC
