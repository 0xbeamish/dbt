{{ config(materialized="table", snowflake_warehouse="EXCHANGE_LABELS") }}
with
    labels as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("dim_binance_us_exchange_metadata"),
                    ref("dim_coinone_exchange_metadata"),
                    ref("dim_ftx_us_exchange_metadata"),
                    ref("dim_manually_tagged_exchange_metadata"),
                ]
            )
        }}
    )

select
    address,
    chain,
    exchange_id,
    deposit_wallet,
    withdraw_wallet,
    country,
    subregion,
    region
from labels
left join {{ ref("country_regions_seed") }} using (country)
