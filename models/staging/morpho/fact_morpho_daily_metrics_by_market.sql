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
                ref("fact_morpho_arbitrum_daily_metrics_by_market"),
                ref("fact_morpho_base_daily_metrics_by_market"),
                ref("fact_morpho_ethereum_daily_metrics_by_market"),
                ref("fact_morpho_katana_daily_metrics_by_market"),
                ref("fact_morpho_optimism_daily_metrics_by_market"),
                ref("fact_morpho_unichain_daily_metrics_by_market"),
                ref("fact_morpho_hyperevm_daily_metrics_by_market"),
                ref("fact_morpho_monad_daily_metrics_by_market"),
                ref("fact_morpho_plasma_daily_metrics_by_market"),
                ref("fact_morpho_plume_daily_metrics_by_market"),
                ref("fact_morpho_polygon_daily_metrics_by_market"),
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

    -- Note there are sometimes some SLIGHTLY negative values due to rounding errors so we just set them to 0
    case when collat_native < 0 then 0 else collat_native end as collat_native,
    case when collateral < 0 then 0 else collateral end as collateral,
    case when supply_native < 0 then 0 else supply_native end as supply_native,
    case when supply < 0 then 0 else supply end as supply,
    case when borrow_native < 0 then 0 else borrow_native end as borrow_native,
    case when borrow < 0 then 0 else borrow end as borrow,
    case when tvl < 0 then 0 else tvl end as tvl,
    -- Cap daily interest fees: if fees exceed 1% of borrow balance in a single day (~3,650% APR),
    -- treat as anomalous (bogus AccrueInterest from non-standard IRMs on permissionless markets)
    case
        when interest_fees_native < 0 then 0
        when borrow > 0 and interest_fees / borrow > 0.01 then 0
        when borrow = 0 and interest_fees_native > 0 then 0
        else interest_fees_native
    end as interest_fees_native,
    case
        when interest_fees < 0 then 0
        when borrow > 0 and interest_fees / borrow > 0.01 then 0
        when borrow = 0 and interest_fees > 0 then 0
        else interest_fees
    end as interest_fees
FROM unioned
where (supply - borrow) >=0  -- Some unlisted markets also cause DQ issues specifically where there are more borrows than there is supply so we filter these out
  -- Exclude a specific Plume wash-lending market whose collateral token has no USD price
  -- in any of our sources. The market sat at 100% utilization with supply == borrow to the
  -- penny, inflating outstanding borrows by ~$1B overnight on 2026-04-02. See Morpho Plume
  -- market id below.
  and id <> '0x82e7ab8ccabaac59b5f397507ed031ebf19a9a5b2657c00c93bc2423cd0a890d'
