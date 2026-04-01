{{
    config(
        materialized="table",
        snowflake_warehouse="AAVE",
        database="aave",
        schema="core",
        alias="ez_metrics_by_version",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

with metrics_by_version as (
    select
        date
        , case
            when app = 'AAVE V2' then 'V2'
            when app = 'AAVE V3' then 'V3'
            when app = 'AAVE Horizon' then 'Horizon'
            else app
        end as version
        , sum(borrows_usd) as lending_loans
        , sum(supply_usd) as lending_deposits
        -- Tokens with no deposits but active borrows (e.g. GHO, which is minted/borrowed
        -- as a CDP stablecoin, not supplied by depositors) would produce negative TVL.
        -- Floor these to 0 so they don't drag down the aggregate.
        , sum(
            case
                when coalesce(supply_usd, 0) <= 0 and coalesce(borrows_usd, 0) > 0 then 0
                else coalesce(supply_usd, 0) - coalesce(borrows_usd, 0)
            end
        ) as tvl
        , (sum(coalesce(interest_rate_fees, 0)) - sum(coalesce(deposit_revenue, 0))) / nullif(sum(supply_usd), 0) as net_interest_margin
    from {{ ref('fact_aave_deposits_borrows_lender_revenue') }}
    group by 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['metrics_by_version'], column_name='version') }}
)

select
    date_spine.date
    , date_spine.version
    , metrics_by_version.lending_loans
    , metrics_by_version.lending_deposits
    , metrics_by_version.tvl
    , metrics_by_version.net_interest_margin
from date_spine
left join metrics_by_version using (date, version)
