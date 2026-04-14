{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="LABELS",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="DIM_GEO_ADDRESS_LABELS_GCS",
        snowflake_warehouse="MEDIUM",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': '[paypal, lightspark]'
            })
        }}",
        unique_key=["address", "chain"],
        group="snowflake_to_bigquery_share_dbt"
    )
}}

select
    address
    , chain
    , country
    , subregion
    , region
    , source
    , last_updated::TIMESTAMP_NTZ(6) as created_on
    , last_updated::TIMESTAMP_NTZ(6) as modified_on
from pc_dbt_db.prod.dim_geo_labels
