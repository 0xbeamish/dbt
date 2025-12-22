{{
    config(
        materialized="table",
        snowflake_warehouse="SONNE_FINANCE",
        database="sonne_finance",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

with
    sonne_by_market as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_sonne_base_borrows_deposits"),
                    ref("fact_sonne_optimism_borrows_deposits"),
                ],
            )
        }}
    )
    , sonne_by_chain as (
        select
            date
            , chain
            , sum(daily_borrows_usd) as daily_borrows_usd
            , sum(daily_supply_usd) as daily_supply_usd
            , sum(tvl) as tvl
            , sum(interest_rate_fees) as interest_rate_fees
            , sum(reserve_factor_fees) as revenue
        from sonne_by_market
        group by 1, 2
    )

select
    sonne_by_chain.date
    , 'sonne' as artemis_id
    , sonne_by_chain.chain

    --Usage Data

    -- Sonne finance was hacked on 2024-05-13. For some reason the contracts still return values so must hardcode 0 post-hack
    , case when sonne_by_chain.date <= '2024-05-13' then sonne_by_chain.daily_borrows_usd else 0 end as lending_loans
    , case when sonne_by_chain.date <= '2024-05-13' then sonne_by_chain.daily_supply_usd else 0 end as lending_deposits
    , case when sonne_by_chain.date <= '2024-05-13' then sonne_by_chain.tvl else 0 end as tvl
    , case when sonne_by_chain.date <= '2024-05-13' then sonne_by_chain.interest_rate_fees else 0 end as lending_interest_fees
    , case when sonne_by_chain.date <= '2024-05-13' then sonne_by_chain.interest_rate_fees else 0 end as fees
    , case when sonne_by_chain.date <= '2024-05-13' then sonne_by_chain.revenue else 0 end as revenue
from sonne_by_chain
where sonne_by_chain.date < to_date(sysdate())