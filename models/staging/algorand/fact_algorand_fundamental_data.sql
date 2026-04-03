{{config(
    materialized = 'table',
    snowflake_warehouse = 'ALGORAND',
    pre_hook=[
        "{{ refresh_iceberg_table('ez_algorand_metrics_iceberg') }}",
        "{{ create_iceberg_table('ez_algorand_metrics_iceberg') }}",
        "{{ refresh_iceberg_table_execute('ez_algorand_metrics_iceberg') }}"
    ]
)}}

SELECT
    *
FROM {{ source('PC_DBT_DB', 'ez_algorand_metrics_iceberg') }}
QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY date DESC) = 1
