
{{
    config(
        materialized='table',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        cluster_by='date',
        tags=['aleo'],
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}
SELECT
    *
FROM {{ ref('ez_aleo_metrics_bigquery') }}
