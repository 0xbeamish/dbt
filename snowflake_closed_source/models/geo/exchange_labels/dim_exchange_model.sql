{{ config(materialized="table", snowflake_warehouse="TIMEZONE") }}

with
    models as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("dim_arbitrum_exchange_model"),
                    ref("dim_avalanche_exchange_model"),
                    ref("dim_base_exchange_model"),
                    ref("dim_bsc_exchange_model"),
                    ref("dim_ethereum_exchange_model"),
                    ref("dim_optimism_exchange_model"),
                    ref("dim_polygon_exchange_model"),
                    ref("dim_celo_exchange_model"),
                    ref("dim_solana_exchange_model"),
                    ref("dim_ton_exchange_model"),
                    ref("dim_tron_exchange_model"),
                ]
            )
        }}
    )

select address, chain, country, subregion, region
from models
