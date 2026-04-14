
{{
    config(
        materialized='table',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        cluster_by='date',
        tags=['stellar'],
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}
SELECT
    *
FROM {{ ref('fact_stellar_wisdomtree_rwas') }}
