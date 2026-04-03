{{config(
    materialized = 'table',
    snowflake_warehouse = 'CARDANO',
    pre_hook=[
        "{{ refresh_iceberg_table('ez_cardano_fundamental_data_iceberg') }}",
        "{{ create_iceberg_table('ez_cardano_fundamental_data_iceberg') }}",
        "{{ refresh_iceberg_table_execute('ez_cardano_fundamental_data_iceberg') }}"
    ]
)}}

SELECT
    *
FROM {{ source('PC_DBT_DB', 'ez_cardano_fundamental_data_iceberg') }}
QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY date DESC) = 1
