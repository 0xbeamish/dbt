{{
    config(
        materialized="table",
        snowflake_warehouse="MORPHO",
    )
}}

with unioned as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_morpho_base_daily_metrics_by_market"),
                ref("fact_morpho_ethereum_daily_metrics_by_market"),
                ref("fact_morpho_katana_daily_metrics_by_market"),
                ref("fact_morpho_unichain_daily_metrics_by_market"),
                ref("fact_morpho_hyperevm_daily_metrics_by_market"),
                ref("fact_morpho_polygon_daily_metrics_by_market"),
                ref("fact_morpho_arbitrum_daily_metrics_by_market"),
                ref("fact_morpho_plasma_daily_metrics_by_market"),
                ref("fact_morpho_plume_daily_metrics_by_market"),
                ref("fact_morpho_worldchain_daily_metrics_by_market"),
            ]
        )
    }}
)
SELECT
    date,
    chain,
    id,
    loan_token,
    loan_symbol,
    collateral_token,
    collat_symbol,
    collat_native,
    collateral,
    supply_native,
    supply,
    borrow_native,
    borrow,
    case when tvl < 0 then 0 else tvl end as tvl,
    interest_fees_native,
    interest_fees
FROM unioned
