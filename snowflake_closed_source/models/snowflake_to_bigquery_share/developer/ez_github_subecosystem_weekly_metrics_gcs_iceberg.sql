{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="DEVELOPER",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="ez_github_subecosystem_weekly_metrics_gcs",
        snowflake_warehouse="MEDIUM",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': 'optimism'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.date >= dateadd('day', -5, sysdate())"],
        partition_by=["date"],
        unique_key=["date", "ecosystem_name", "ecosystem_id", "subecosystem_name"],
        group="snowflake_to_bigquery_share_dbt"
    )
}}

SELECT
    *
FROM RESULTS.EZ_METRICS_RAW.ez_github_subecosystem_weekly_metrics
WHERE
    1=1
{% if is_incremental() %}
    AND date >= (SELECT dateadd('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
