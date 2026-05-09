{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="PYUSD",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="EZ_PYUSD_METRICS_GCS",
        snowflake_warehouse="MEDIUM",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': 'paypal'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.date >= dateadd('day', -5, sysdate())"],
        partition_by=["date"],
        unique_key=["date"],
        group="snowflake_to_bigquery_share_dbt"
    )
}}

select
    * EXCLUDE(created_on, modified_on)
    , created_on::TIMESTAMP_NTZ(6) as created_on
    , modified_on::TIMESTAMP_NTZ(6) as modified_on
FROM RESULTS.EZ_METRICS.ez_pyusd_metrics
WHERE
    1=1
{% if is_incremental() %}
    AND date >= (SELECT dateadd('day', -3, MAX(date)) FROM {{ this }})
{% endif %}
