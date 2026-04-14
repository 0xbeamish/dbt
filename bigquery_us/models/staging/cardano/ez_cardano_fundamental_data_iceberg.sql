{{
    config(
        materialized='table',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        cluster_by='date',
        tags=['cardano'],
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}

SELECT
    *
FROM {{ source('CARDANO_TRANSFER', 'ez_cardano_fundamental_data') }}
