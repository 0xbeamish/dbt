{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="ETHEREUM",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="FACT_ETHEREUM_STABLECOIN_TRANSFERS_GCS",
        snowflake_warehouse="MEDIUM",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': '[paypal, lightspark]'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.block_timestamp >= dateadd('day', -5, sysdate())"],
        partition_by=["DAY(block_timestamp)"],
        unique_key=["tx_hash", "index"],
        group="snowflake_to_bigquery_share_dbt"
    )
}}

{{ stablecoin_transfers_iceberg("ethereum") }}
