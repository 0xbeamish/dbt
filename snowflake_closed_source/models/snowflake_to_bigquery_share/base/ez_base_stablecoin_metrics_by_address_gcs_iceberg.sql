{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="BASE",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="EZ_BASE_STABLECOIN_METRICS_BY_ADDRESS_GCS",
        snowflake_warehouse="MEDIUM",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': 'lightspark'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.DATE >= dateadd('day', -5, sysdate())"],
        partition_by=["DATE"],
        unique_key=["unique_id"],
        group="snowflake_to_bigquery_share_dbt"
    )
}}

SELECT
    * EXCLUDE(CREATED_ON, MODIFIED_ON),
    CREATED_ON::TIMESTAMP_NTZ(6) AS CREATED_ON,
    MODIFIED_ON::TIMESTAMP_NTZ(6) AS MODIFIED_ON
FROM RESULTS.EZ_METRICS_BY_DIMENSION.ez_base_stablecoin_metrics_by_address_with_labels
WHERE
    1=1
{% if is_incremental() %}
    AND DATE >= (SELECT dateadd('day', -3, MAX(DATE)) FROM {{ this }})
{% endif %}
