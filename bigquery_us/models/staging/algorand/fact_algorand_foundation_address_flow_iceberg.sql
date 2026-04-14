
{{
    config(
        materialized='table',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        cluster_by='date',
        tags=['algorand'],
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}
SELECT
    *
FROM {{ ref('fact_algorand_foundation_address_flow') }}
