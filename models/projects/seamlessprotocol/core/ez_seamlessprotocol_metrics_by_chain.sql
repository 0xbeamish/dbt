{{
    config(
        materialized="table",
        snowflake_warehouse="SEAMLESSPROTOCOL",
        database="seamlessprotocol",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    seamless_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_seamless_protocol_base_borrows_deposits_gold"),
                ],
            )
        }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=['seamless_by_chain'],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , 'seamless' as app
    , 'DeFi' as category
    , date_spine.chain

    -- Standardized metrics
    , seamless_by_chain.daily_borrows_usd as lending_loans
    , seamless_by_chain.daily_supply_usd as lending_deposits
from date_spine
left join seamless_by_chain using (date, chain)