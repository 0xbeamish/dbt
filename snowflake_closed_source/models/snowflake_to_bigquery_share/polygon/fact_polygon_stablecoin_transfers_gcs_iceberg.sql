{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="POLYGON",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="FACT_POLYGON_STABLECOIN_TRANSFERS_GCS",
        snowflake_warehouse="ANALYTICS_XL",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': 'lightspark'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.block_timestamp >= dateadd('day', -5, sysdate())"],
        partition_by=["DAY(block_timestamp)"],
        unique_key=["tx_hash", "index"],
        group="snowflake_to_bigquery_share_dbt"
    )
}}

{{ stablecoin_transfers_iceberg("polygon") }}
