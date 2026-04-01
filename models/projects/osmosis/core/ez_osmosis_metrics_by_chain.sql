{{
    config(
        materialized="table",
        snowflake_warehouse="OSMOSIS",
        database="osmosis",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with osmosis_data as (
    SELECT
        date
        , price
        , market_cap
        , fdmc
        , token_volume
        , txns
        , dau
        , fees
        , chain_spot_volume
        , spot_volume
        , tvl
        , chain_fees
        , spot_fees
        , lp_fee_allocation
        , validator_fee_allocation
        , revenue
        , weekly_commits_core_ecosystem
        , weekly_commits_sub_ecosystem
        , weekly_developers_core_ecosystem
        , weekly_developers_sub_ecosystem
    FROM {{ ref("ez_osmosis_metrics") }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['osmosis_data']) }}
)

SELECT
    date_spine.date
    , 'osmosis' as artemis_id
    , 'osmosis' as chain
    -- Standardized Metrics
    -- Market Data
    , osmosis_data.price
    , osmosis_data.market_cap
    , osmosis_data.fdmc
    , osmosis_data.token_volume
    -- Chain Metrics
    , osmosis_data.txns as chain_txns
    , osmosis_data.txns as txns
    , osmosis_data.dau as chain_dau
    , osmosis_data.dau as dau
    , osmosis_data.fees / nullif(osmosis_data.txns, 0) as chain_avg_txn_fee
    , osmosis_data.chain_spot_volume -- Osmosis is both a DEX and a chain
    , osmosis_data.spot_volume
    , osmosis_data.tvl

    -- Fee Metrics
    , osmosis_data.chain_fees
    , osmosis_data.spot_fees
    , osmosis_data.fees as fees
    , osmosis_data.lp_fee_allocation
    , osmosis_data.validator_fee_allocation

    -- Financial Metrics
    , osmosis_data.revenue

    -- Crypto Metrics
    -- Developer Metrics
    , osmosis_data.weekly_commits_core_ecosystem
    , osmosis_data.weekly_commits_sub_ecosystem
    , osmosis_data.weekly_developers_core_ecosystem
    , osmosis_data.weekly_developers_sub_ecosystem
FROM date_spine
LEFT JOIN osmosis_data using (date)