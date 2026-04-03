{{config(
    materialized = 'table',
    snowflake_warehouse = 'ALEO',
    pre_hook=[
        "{{ refresh_iceberg_table('ez_aleo_metrics_bigquery_iceberg') }}",
        "{{ create_iceberg_table('ez_aleo_metrics_bigquery_iceberg') }}",
        "{{ refresh_iceberg_table_execute('ez_aleo_metrics_bigquery_iceberg') }}"
    ]
)}}

SELECT
    *
FROM {{ source('PC_DBT_DB', 'ez_aleo_metrics_bigquery_iceberg') }}
QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY date DESC) = 1
