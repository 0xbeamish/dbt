{{ config(materialized="table", snowflake_warehouse="TIMEZONE") }}

with
    models as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("dim_arbitrum_geo_timezone_model"),
                    ref("dim_avalanche_geo_timezone_model"),
                    ref("dim_base_geo_timezone_model"),
                    ref("dim_bsc_geo_timezone_model"),
                    ref("dim_ethereum_geo_timezone_model"),
                    ref("dim_optimism_geo_timezone_model"),
                    ref("dim_polygon_geo_timezone_model"),
                    ref("dim_celo_geo_timezone_model"),
                    ref("dim_ton_geo_timezone_model"),
                    ref("dim_tron_geo_timezone_model"),
                    ref("dim_solana_geo_timezone_model"),
                ]
            )
        }}
    )

select address, chain, null as country, null as subregion, region
from models
