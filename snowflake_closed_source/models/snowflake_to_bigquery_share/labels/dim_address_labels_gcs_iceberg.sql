{{
    config(
        materialized="incremental",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="LABELS",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="DIM_ADDRESS_LABELS_GCS",
        snowflake_warehouse="MEDIUM",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': '[paypal, lightspark]'
            })
        }}",
        incremental_predicates=["DBT_INTERNAL_DEST.modified_on >= dateadd('day', -5, sysdate())"],
        partition_by=["DAY(modified_on)"],
        unique_key=["address", "chain"],
        group="snowflake_to_bigquery_share_dbt"
    )
}}

select
    address
    , name
    , friendly_name
    , artemis_application_id
    , artemis_category_id
    , artemis_sub_category_id
    , chain
    , last_updated::TIMESTAMP_NTZ(6) as created_on
    , last_updated::TIMESTAMP_NTZ(6) as modified_on
from pc_dbt_db.prod.dim_all_addresses_labeled_gold
WHERE
    1=1
{% if is_incremental() %}
    AND last_updated >= (SELECT dateadd('day', -3, MAX(modified_on)) FROM {{ this }})
{% endif %}
