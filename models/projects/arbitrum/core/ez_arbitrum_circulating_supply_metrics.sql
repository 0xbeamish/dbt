{{
    config(
        materialized="table",
        snowflake_warehouse="ARBITRUM",
        database="arbitrum",
        schema="core",
        alias="ez_circulating_supply_metrics",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with supply_events as (
    SELECT
        date,
        airdrop_amount + investor_team_unlock_amount + arbitrum_foundation_unlocks_amount + dao_emissions_amount as daily_emissions,
        0 as daily_burns,
        total_vested_supply
    FROM {{ ref("fact_arbitrum_all_supply_events") }}
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'supply_events'
        ]
    ) }}
)

SELECT
    date_spine.date,
    supply_events.daily_emissions,
    supply_events.daily_burns,
    supply_events.daily_emissions - supply_events.daily_burns as daily_net_emissions,
    sum(supply_events.daily_emissions - supply_events.daily_burns) over (order by date_spine.date rows between unbounded preceding and current row) as circulating_supply,
    supply_events.total_vested_supply
FROM date_spine
LEFT JOIN supply_events USING (date)