{{config(
    materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="SQUADS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="DIM_SQUADS_USDC_HOLDERS_TABLE",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'usdc_supply'
        }) }}",
        snowflake_warehouse='ICEBERG_SHARING'
)}}

select *
from pc_dbt_db.prod.dim_squads_usdc_holders_table