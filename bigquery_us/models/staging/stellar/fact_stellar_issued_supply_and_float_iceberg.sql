
{{
    config(
        materialized='table',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        tags=['stellar'],
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}
SELECT
    *
FROM {{ ref('fact_stellar_issued_supply_and_float') }}
