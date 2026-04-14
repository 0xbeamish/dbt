{{ config(materialized="table", snowflake_warehouse="EVM_ADDRESS_PROPAGATION") }}
with
    models as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("dim_arbitrum_address_propagation_model"),
                    ref("dim_avalanche_address_propagation_model"),
                    ref("dim_base_address_propagation_model"),
                    ref("dim_bsc_address_propagation_model"),
                    ref("dim_celo_address_propagation_model"),
                    ref("dim_ethereum_address_propagation_model"),
                    ref("dim_optimism_address_propagation_model"),
                    ref("dim_polygon_address_propagation_model"),
                ]
            )
        }}
    )

select address, chain, country, subregion, region
from models
