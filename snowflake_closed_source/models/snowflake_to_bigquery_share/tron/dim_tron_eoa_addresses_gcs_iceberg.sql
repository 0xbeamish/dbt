{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="TRON",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': 'lightspark'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.last_updated_at >= dateadd('day', -5, sysdate())"],
        partition_by=["DAY(last_updated_at)"],
        unique_key=["address"],
        alias="DIM_TRON_EOA_ADDRESSES_GCS",
        group="snowflake_to_bigquery_share_dbt",
        snowflake_warehouse='MEDIUM'
    )
}}

SELECT
    * EXCLUDE(last_updated_at),
    last_updated_at::TIMESTAMP_NTZ(6) AS last_updated_at
FROM pc_dbt_db.prod.dim_tron_eoa_addresses
WHERE
    1=1
{% if is_incremental() %}
    AND last_updated_at >= (SELECT dateadd('day', -3, MAX(last_updated_at)) FROM {{ this }})
{% endif %}
