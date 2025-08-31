{{config(
    materialized="table",
        table_format="iceberg",
        database="ARTEMIS_ICEBERG",
        schema="SQUADS",
        external_volume="ICEBERG_EXTERNAL_VOLUME_INTERNAL",
        alias="DIM_USDC_HOLDERS",
        post_hook = "{{ merge_tags_dict({
            'duckdb': 'true',
            'order_by': 'usdc_supply'
        }) }}"
)}}

select * 
from pc_dbt_db.prod.dim_squads_usdc_holders_table
order by usdc_supply desc