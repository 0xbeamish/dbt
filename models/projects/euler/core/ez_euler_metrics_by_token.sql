{{
    config(
        snowflake_warehouse="EULER",
        materialized="table",
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

-- Each Euler vault is 1:1 with an underlying asset (asset_address). The vault's
-- own `symbol` is the eToken receipt name (e.g. eUSDC-80) — for a customer-facing
-- per-token rollup we want the underlying asset symbol (e.g. USDC), so we join
-- to dim_coingecko_token_map on asset_address and fall back to the raw symbol
-- when no mapping exists.
with lending_metrics as (
    select
        v.date
        , upper(coalesce(cg.symbol, v.symbol, 'OTHER')) as token
        , sum(v.total_assets_usd) as lending_deposits
        , sum(v.total_borrows_usd) as lending_loans
        , sum(v.cash_usd) as tvl
        , sum(v.gross_interest_usd) as lending_interest_fees
        , sum(v.protocol_fees_usd) as revenue
        , sum(v.total_borrows_native) as lending_loans_native
        , sum(v.total_assets_native) as lending_deposits_native
        , sum(v.cash_native) as tvl_native
    from {{ ref("fact_euler_data_by_vault") }} v
    left join {{ ref("dim_coingecko_token_map") }} cg
        on lower(cg.contract_address) = lower(v.asset_address)
        and lower(cg.chain) = lower(v.chain)
    group by 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['lending_metrics'], column_name='token') }}
)

select
    date_spine.date
    , date_spine.token

    -- Standardized lending metrics
    , lending_metrics.lending_loans
    , lending_metrics.lending_loans_native
    , lending_metrics.lending_deposits
    , lending_metrics.lending_deposits_native
    , lending_metrics.tvl
    , lending_metrics.tvl_native

    -- Fee metrics
    , lending_metrics.lending_interest_fees
    , lending_metrics.lending_interest_fees as fees
    , lending_metrics.revenue

    -- Bespoke
    , coalesce(lending_metrics.lending_loans, 0) / nullif(lending_metrics.lending_deposits, 0) as utilization_ratio
from date_spine
left join lending_metrics
    on date_spine.date = lending_metrics.date
    and date_spine.token = lending_metrics.token
where {{ filter_null_metrics(['lending_metrics']) }}
