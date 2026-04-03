{{config(
    materialized = 'table',
    snowflake_warehouse = 'STELLAR',
    pre_hook=[
        "{{ refresh_iceberg_table('fact_stellar_wisdomtree_rwas_iceberg') }}",
        "{{ create_iceberg_table('fact_stellar_wisdomtree_rwas_iceberg') }}",
        "{{ refresh_iceberg_table_execute('fact_stellar_wisdomtree_rwas_iceberg') }}"
    ]
)}}

SELECT
    *
FROM {{ source('PC_DBT_DB', 'fact_stellar_wisdomtree_rwas_iceberg') }}
QUALIFY ROW_NUMBER() OVER (PARTITION BY date, ticker ORDER BY date DESC) = 1
