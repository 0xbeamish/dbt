{{
    config(
        materialized="table",
        snowflake_warehouse="MOONWELL",
        database="moonwell",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    moonwell_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_moonwell_base_borrows_deposits"),
                ],
            )
        }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=['moonwell_by_chain'],
            column_name='chain'
        ) }}
    )

select
    date_spine.date
    , 'moonwell' as artemis_id
    , date_spine.chain

    -- Standardized Metrics

    -- Usage Metrics
    , moonwell_by_chain.daily_borrows_usd as lending_loans
    , moonwell_by_chain.daily_supply_usd as lending_deposits
from date_spine
left join moonwell_by_chain using (date, chain)