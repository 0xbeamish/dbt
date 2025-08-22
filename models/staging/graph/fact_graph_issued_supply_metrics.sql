{{ config(
    materialized="table",
    snowflake_warehouse="ANALYTICS_XL"
) }}

WITH date_spine AS (
    select date from {{ ref("dim_date_spine") }} where date between '2020-12-13' and to_date(sysdate())
)
, daily_mints_ethereum AS (
    SELECT
        block_timestamp::date as date,
        SUM(amount) as grt_minted_ethereum
    FROM {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE contract_address = lower('0xc944E90C64B2c07662A292be6244BDf05Cda44a7')
        AND from_address = lower('0x0000000000000000000000000000000000000000')
    GROUP BY date
)
, daily_mints_arbitrum AS (
    SELECT
        block_timestamp::date as date,
        SUM(amount) as grt_minted_arbitrum
    FROM {{ source("ARBITRUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE contract_address = lower('0x9623063377AD1B27544C965cCd7342f7EA7e88C7')
        AND from_address = lower('0x0000000000000000000000000000000000000000')
    GROUP BY date
)
, balance_changes AS (
    SELECT
        block_timestamp::date as date,
        AVG(balance) / 1e18 as balance
    FROM {{ source("ETHEREUM_FLIPSIDE", "fact_token_balances") }} 
    WHERE contract_address = lower('0xc944E90C64B2c07662A292be6244BDf05Cda44a7') 
        AND user_address = lower('0x36aFF7001294daE4C2ED4fDEfC478a00De77F090')
    GROUP BY date
)
, date_range AS (
    SELECT 
        MIN(date) as start_date,
        CURRENT_DATE as end_date
    FROM balance_changes
)
, all_dates AS (
    SELECT 
        DATEADD('day', SEQ4(), start_date) as date
    FROM date_range,
        TABLE(GENERATOR(ROWCOUNT => 10000)) -- Adjust if you need more days
    WHERE DATEADD('day', SEQ4(), start_date) <= end_date
)
, bridged_grt as (
    SELECT 
        d.date,
        COALESCE(
            b.balance,
            LAG(b.balance) IGNORE NULLS OVER (ORDER BY d.date)
        ) as balance
    FROM all_dates d
    LEFT JOIN balance_changes b ON d.date = b.date
    ORDER BY d.date
)
, balance_changes_token_lock AS (
    SELECT
        block_timestamp::date as date,
        AVG(balance) / 1e18 as balance
    FROM {{ source("ETHEREUM_FLIPSIDE", "fact_token_balances") }} 
    WHERE contract_address = lower('0xc944E90C64B2c07662A292be6244BDf05Cda44a7') 
        AND user_address = lower('0x32Ec7A59549b9F114c9D7d8b21891d91Ae7F2ca1')
    GROUP BY date
)
, date_range_token_lock AS (
    SELECT 
        MIN(date) as start_date,
        CURRENT_DATE as end_date
    FROM balance_changes_token_lock
)
, all_dates_token_lock AS (
    SELECT 
        DATEADD('day', SEQ4(), start_date) as date
    FROM date_range_token_lock,
        TABLE(GENERATOR(ROWCOUNT => 10000)) -- Adjust if you need more days
    WHERE DATEADD('day', SEQ4(), start_date) <= end_date
)
, token_locked_grt as (
    SELECT 
        d.date,
        COALESCE(
            b.balance,
            LAG(b.balance) IGNORE NULLS OVER (ORDER BY d.date)
        ) as balance_token_lock
    FROM all_dates_token_lock d
    LEFT JOIN balance_changes_token_lock b ON d.date = b.date
    ORDER BY d.date
)
, grt_burned_ethereum AS (
    select
        block_timestamp::date as date,
        sum(amount) as grt_burned_ethereum
    from {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE contract_address = lower('0xc944E90C64B2c07662A292be6244BDf05Cda44a7')
    AND to_address = lower('0x0000000000000000000000000000000000000000')
    group by date
)
, grt_burned_arbitrum AS (
    select
        block_timestamp::date as date,
        sum(amount) as grt_burned_arbitrum
    from {{ source("ARBITRUM_FLIPSIDE", "ez_token_transfers") }}
    WHERE contract_address = lower('0x9623063377AD1B27544C965cCd7342f7EA7e88C7')
    AND to_address = lower('0x0000000000000000000000000000000000000000')
    group by date
)
, coingecko_circulating_supply AS (
    select
        date,
        shifted_token_circulating_supply
    from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
    WHERE coingecko_id = 'the-graph'
)

SELECT
    date,
    10000000000 as initial_supply,  -- 10 billion initial supply
    SUM(grt_minted_ethereum) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) - 10000000000 as cumulative_inflation_ethereum,
    coalesce(SUM(grt_burned_ethereum) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 0) as cumulative_burned_ethereum,
    initial_supply + cumulative_inflation_ethereum - cumulative_burned_ethereum as total_supply_ethereum,
    coalesce(balance, 0) as bridged_grt_arbitrum,
    coalesce(SUM(grt_minted_arbitrum) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 0) as cumulative_mints_arbitrum,
    coalesce(SUM(grt_burned_arbitrum) OVER (ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 0) as cumulative_burned_arbitrum,
    total_supply_ethereum - bridged_grt_arbitrum + cumulative_mints_arbitrum - cumulative_burned_arbitrum as issued_supply,
    coalesce(balance_token_lock, 0) as locked_supply,
    issued_supply - locked_supply as circulating_supply,
    shifted_token_circulating_supply
FROM date_spine
LEFT JOIN daily_mints_ethereum using(date)
LEFT JOIN daily_mints_arbitrum using(date)
LEFT JOIN bridged_grt using(date)
LEFT JOIN grt_burned_ethereum using(date)
LEFT JOIN grt_burned_arbitrum using(date)
LEFT JOIN token_locked_grt using(date)
LEFT JOIN coingecko_circulating_supply using(date)
ORDER BY date
