{{
    config(
        materialized="table",
        snowflake_warehouse="BSC",
    )
}}

WITH date_range AS (
    SELECT date
    FROM PC_DBT_DB.prod.dim_date_spine
    WHERE date BETWEEN DATE '2017-07-25' AND (TO_DATE(SYSDATE()) - 1)
),
eth_burns AS (
    SELECT 
        block_timestamp::date AS date,
        SUM(TRY_CAST(decoded_log:"value"::STRING AS FLOAT) / 1e18) AS amount
    FROM ethereum_flipside.core.ez_decoded_event_logs
    WHERE contract_address = LOWER('0xB8c77482e45F1F44dE1745F52C74426C631bDD52')
      AND event_name = 'Burn'
      AND block_timestamp::date NOT IN ('2019-05-16', '2019-04-23', '2023-01-29')
    GROUP BY block_timestamp::date
),
bsc_burns AS (
    SELECT 
        block_timestamp::date AS date,
        SUM(amount) AS amount
    FROM bsc_flipside.core.ez_native_transfers
    WHERE to_address = LOWER('0x000000000000000000000000000000000000dead')
    GROUP BY block_timestamp::date
),
beacon_chain_burns AS (
    SELECT column1 AS burn_date, column2 AS amount
    FROM VALUES
        ('2019-07-12'::DATE, 808888.0),
        ('2019-10-17'::DATE, 2061888.0),
        ('2020-01-18'::DATE, 2216888.0),
        ('2020-04-18'::DATE, 3373988.0),
        ('2020-07-18'::DATE, 3477388.0),
        ('2020-10-17'::DATE, 2253021.0),
        ('2021-01-19'::DATE, 3619888.0),
        ('2021-04-16'::DATE, 1099888.0),
        ('2021-07-18'::DATE, 1296728.0),
        ('2021-10-18'::DATE, 1335888.0),
        ('2022-01-17'::DATE, 1678090.81),
        ('2022-04-19'::DATE, 1830382.48),
        ('2022-07-13'::DATE, 1955413.52),
        ('2022-10-13'::DATE, 2060319.17),
        ('2023-01-17'::DATE, 2057313.29),
        ('2023-04-14'::DATE, 2019476.2269877),
        ('2023-07-19'::DATE, 1991106.82),
        ('2023-10-16'::DATE, 2138868.29),
        ('2024-01-17'::DATE, 2139945.12)
), 
combined_burns AS (
    SELECT date, amount FROM eth_burns
    UNION ALL
    SELECT date, amount FROM bsc_burns
    UNION ALL
    SELECT burn_date, amount FROM beacon_chain_burns
),
daily_burns AS (
    SELECT
        dr.date,
        COALESCE(cb.amount, 0) AS amount
    FROM date_range dr
    LEFT JOIN combined_burns cb ON dr.date = cb.date
),
aggregated_burns AS (
    SELECT
        date,
        SUM(amount) AS daily_burned
    FROM daily_burns
    GROUP BY date
),
cumulative_burns AS (
    SELECT
        date,
        daily_burned,
        SUM(daily_burned) OVER (ORDER BY date) + 986823 AS cumulative_burned
    FROM aggregated_burns
)
SELECT
    cb.date,
    200000000.0 AS max_supply_native,
    cb.daily_burned,
    cb.cumulative_burned AS burned_tokens,
    max_supply_native - burned_tokens AS total_supply_native,
    total_supply_native - 80000000 as issued_supply_native,
    total_supply_native - 80000000.0 AS circulating_supply_native
FROM cumulative_burns cb
ORDER BY cb.date