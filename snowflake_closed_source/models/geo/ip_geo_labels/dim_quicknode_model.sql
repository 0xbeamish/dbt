{{ config(materialized="table", snowflake_warehouse="QUICKNODE") }}
with
    models as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("dim_quicknode_ethereum_model"),
                    ref("dim_quicknode_solana_model"),
                    ref("dim_quicknode_base_model"),
                    ref("dim_quicknode_celo_model"),
                    ref("dim_quicknode_bsc_model"),
                    ref("dim_quicknode_tron_model"),
                ]
            )
        }}
    )

select address, chain, city, country, subregion, region, isp_name
from models
-- Add this to remove countries that are not tracked
-- If you are looking to add new countries add them to country_regions_seed
where city is not null and country is not null and subregion is not null and region is not null
