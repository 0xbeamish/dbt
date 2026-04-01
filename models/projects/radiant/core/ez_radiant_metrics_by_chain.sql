{{
    config(
        materialized="table",
        snowflake_warehouse="RADIANT",
        database="radiant",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    radiant_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_radiant_arbitrum_borrows_deposits_gold"),
                    ref("fact_radiant_bsc_borrows_deposits_gold"),
                    ref("fact_radiant_ethereum_borrows_deposits_gold"),
                ],
            )
        }}
    )
    , token_incentives as (
        select date, chain, amount_native, amount_usd from {{ ref("fact_radiant_token_incentives") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'radiant_by_chain',
                'token_incentives'
            ],
            column_name='chain'
        ) }}
    )
select
    date_spine.date
    , 'radiant' as artemis_id
    , date_spine.chain

    -- Standardized metrics
    , radiant_by_chain.daily_borrows_usd as lending_loans
    , radiant_by_chain.daily_supply_usd as lending_deposits

    -- Supply data
    , token_incentives.amount_native as gross_emissions_native
    , token_incentives.amount_usd as gross_emissions
from date_spine
left join radiant_by_chain using (date, chain)
left join token_incentives using (date, chain)