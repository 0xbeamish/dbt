{{config(
    materialized = 'table',
    snowflake_warehouse = 'STELLAR',
    pre_hook=[
        "{{ refresh_iceberg_table('fact_stellar_issued_supply_and_float_iceberg') }}",
        "{{ create_iceberg_table('fact_stellar_issued_supply_and_float_iceberg') }}",
        "{{ refresh_iceberg_table_execute('fact_stellar_issued_supply_and_float_iceberg') }}"
    ]
)}}

SELECT
    *
FROM {{ source('PC_DBT_DB', 'fact_stellar_issued_supply_and_float_iceberg') }}
WHERE date >= '2022-01-01'
QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY date DESC) = 1
