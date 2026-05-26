{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="ETHEREUM",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="DIM_ETHEREUM_CONTRACT_ADDRESSES_GCS",
        snowflake_warehouse="MEDIUM",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': 'lightspark'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.block_timestamp >= dateadd('day', -5, sysdate())"],
        partition_by=["DAY(block_timestamp)"],
        unique_key=["contract_address"],
        group="snowflake_to_bigquery_share_dbt"
    )
}}

SELECT
    * EXCLUDE(block_timestamp),
    block_timestamp::TIMESTAMP_NTZ(6) AS block_timestamp
FROM RESULTS.EZ_METRICS_RAW.dim_ethereum_contract_addresses
WHERE
    1=1
{% if is_incremental() %}
    AND block_timestamp >= (SELECT dateadd('day', -3, MAX(block_timestamp)) FROM {{ this }})
{% endif %}
qualify row_number() over (partition by contract_address order by block_timestamp desc) = 1
