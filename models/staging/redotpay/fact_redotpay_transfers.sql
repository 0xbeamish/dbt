{{
    config(
        materialized="incremental",
        snowflake_warehouse="REDOTPAY",
        incremental_strategy="merge",
        unique_key=["tx_hash", "index", "chain"],
    )
}}

with unioned as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_redotpay_ethereum_transfers"),
                ref("fact_redotpay_bsc_transfers"),
                ref("fact_redotpay_polygon_transfers"),
                ref("fact_redotpay_arbitrum_transfers"),
                ref("fact_redotpay_base_transfers"),
                ref("fact_redotpay_sonic_transfers"),
                ref("fact_redotpay_tron_transfers"),
                ref("fact_redotpay_solana_transfers"),
            ],
            source_column_name=none,
        )
    }}
)

select *
from unioned
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
