{{
    config(
        materialized="table",
        snowflake_warehouse="SONNE_FINANCE",
        database="sonne_finance",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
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
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=['sonne_by_chain'],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , 'sonne' as artemis_id
    , date_spine.chain

    --Usage Data

    -- Sonne finance was hacked on 2024-05-13. For some reason the contracts still return values so must hardcode 0 post-hack
    , case when date_spine.date <= '2024-05-13' then sonne_by_chain.daily_borrows_usd else 0 end as lending_loans
    , case when date_spine.date <= '2024-05-13' then sonne_by_chain.daily_supply_usd else 0 end as lending_deposits
    , case when date_spine.date <= '2024-05-13' then sonne_by_chain.tvl else 0 end as tvl
    , case when date_spine.date <= '2024-05-13' then sonne_by_chain.interest_rate_fees else 0 end as lending_interest_fees
    , case when date_spine.date <= '2024-05-13' then sonne_by_chain.interest_rate_fees else 0 end as fees
    , case when date_spine.date <= '2024-05-13' then sonne_by_chain.revenue else 0 end as revenue
from date_spine
left join sonne_by_chain using (date, chain)