{{ config(
    materialized='table',
    unique_key='date',
    snowflake_warehouse='JUPITER'
) }}


SELECT
    date,
    buyback,
    buyback - lag(buyback) over (order by date asc) as buyback_daily,
    foundation_cold,
    foundation_hot,
    team_cold,
    team_hot,
    team_hot_balance_2,
    jup_dao,
    intermediate_burn_balance,
    cum_burn,
    10000000000 as max_supply,
    10000000000 - coalesce(intermediate_burn_balance, 0) - coalesce(cum_burn, 0) as total_supply,
    10000000000 - coalesce(intermediate_burn_balance, 0) - coalesce(cum_burn, 0)
        - (coalesce(foundation_cold, 0) + coalesce(foundation_hot, 0) + coalesce(buyback, 0)) - coalesce(jup_dao, 0) as issued_supply,
    10000000000 - coalesce(intermediate_burn_balance, 0) - coalesce(cum_burn, 0)
        - (coalesce(foundation_cold, 0) + coalesce(foundation_hot, 0) + coalesce(team_cold, 0) + coalesce(team_hot, 0) + coalesce(team_hot_balance_2, 0) + coalesce(buyback, 0)) - coalesce(jup_dao, 0) as circulating_supply
FROM {{ ref('fact_jupiter_supply_balances_daily') }}
ORDER BY date