{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
        alias="fact_pumpfun_issued_supply_and_float",
    )
}}

WITH date_spine AS (
  SELECT
    DATEADD(day, seq4(), DATE '2025-07-13') AS day
  FROM TABLE(GENERATOR(ROWCOUNT => 3000))
  WHERE DATEADD(day, seq4(), DATE '2025-07-13') <= CURRENT_DATE -- protocol start date
)
, burns as (
    -- Step 1: pull all burn txns and normalize amount
    select
        block_timestamp::date as day,
        instruction:parsed['info']['amount']::NUMBER / 1e6 as amount_burned
    from {{ source("SOLANA_FLIPSIDE", "fact_events") }}
    where block_timestamp::date > '2025-07-01'
    and event_type = 'burn'
    and instruction:parsed['info']['mint']::STRING = 'pumpCmXqMfrsAkQ5r49WcJnRayYRqmXz6ae8H7H9Dfn'
)
, daily as (
    -- Step 2: aggregate per day
    select
        day,
        sum(amount_burned) as daily_burned
    from burns
    group by day
)
, buybacks as (
    select
        date,
        pump_tokens_bought as daily_buybacks,
        SUM(pump_tokens_bought) OVER (ORDER BY date) as cumulative_buybacks
    from {{ ref("fact_pumpfun_buybacks") }}
)


, vesting_schedule as (
    -- Model the vesting unlock schedule for locked tokens
    select
        day,
        case 
            when day < DATE '2026-07-15' then 330000000000 -- Before 1-year cliff: all tokens locked
            when day >= DATE '2031-07-15' then 0 -- After 6 years total: all tokens unlocked
            else 
                -- Linear unlock over 5 years (1,826 days) after cliff
                330000000000 - (
                    330000000000 * 
                    DATEDIFF(day, DATE '2026-07-15', day) / 
                    DATEDIFF(day, DATE '2026-07-15', DATE '2031-07-15')
                )
        end as locked_supply_remaining
    from date_spine
)
-- Step 3: cumulative burn with dynamic locked supply
select
    date_spine.day,
    1000000000000 AS initial_supply,
    sum(daily.daily_burned) over (order by date_spine.day) as cumulative_burned,
    initial_supply - cumulative_burned as total_supply,
    buybacks.cumulative_buybacks as cumulative_buybacks,
    314000000000 + coalesce(buybacks.cumulative_buybacks, 0) AS foundation_supply, --314B = 240B + 30B + 24B + 20B initial allocations
    total_supply - foundation_supply AS issued_supply,
    vesting.locked_supply_remaining as locked_supply,
    issued_supply - locked_supply AS circulating_supply
from date_spine
left join daily on date_spine.day = daily.day
left join buybacks on date_spine.day = buybacks.date
left join vesting_schedule as vesting on date_spine.day = vesting.day
order by date_spine.day