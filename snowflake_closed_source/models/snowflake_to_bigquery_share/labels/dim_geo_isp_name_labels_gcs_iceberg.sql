{{
    config(
        materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="LABELS",
        external_volume="GCS_ICEBERG_EXTERNAL_VOLUME",
        alias="DIM_GEO_ISP_NAME_LABELS_GCS",
        snowflake_warehouse="MEDIUM",
        post_hook="{{
            add_snowflake_object_tag({
                'bigquery_to_snowflake_share': 'lightspark'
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
    , isp_name
from pc_dbt_db.prod.dim_quicknode_model
where chain in ('ethereum', 'solana')
