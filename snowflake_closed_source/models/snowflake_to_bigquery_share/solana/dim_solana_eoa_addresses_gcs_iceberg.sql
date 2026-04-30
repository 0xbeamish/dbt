{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="SOLANA",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': 'lightspark'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.last_tx_date >= dateadd('day', -5, sysdate())"],
        unique_key=["address"],
        partition_by=["last_tx_date"],
        alias="DIM_SOLANA_EOA_ADDRESSES_GCS",
        group="snowflake_to_bigquery_share_dbt",
        snowflake_warehouse='MEDIUM'
    )
}}

SELECT
    *
FROM pc_dbt_db.prod.dim_solana_eoa_addresses
WHERE
    1=1
{% if is_incremental() %}
    AND last_tx_date >= (SELECT dateadd('day', -3, SYSDATE()))
{% endif %}
