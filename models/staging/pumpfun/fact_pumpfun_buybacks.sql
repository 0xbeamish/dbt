{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
        alias="fact_pumpfun_buybacks",
    )
}}

-- Step 1: Raw Buybacks filtered and normalized
WITH pumpfun_buybacks AS (
    SELECT 
        block_timestamp,
        block_timestamp::date AS block_date,
        amount AS sol_amount,
        tx_id,
        tx_to
    FROM {{ source("SOLANA_FLIPSIDE", "fact_transfers") }}
    WHERE tx_from IN (
            '3vkpy5YHqnqJTnA5doWTpcgKyZiYsaXYzYM9wm8s3WTi',
            '88uq8JNL6ANwmow1og7VQD4hte73Jpw8qsUP77BtF6iE'
        )
      AND tx_to NOT IN (
            '6UJoY1CFEymoqMrnmBLeZoemBGiJcySNdR7Jyj2nF848',
            '88uq8JNL6ANwmow1og7VQD4hte73Jpw8qsUP77BtF6iE',
            'DM7aP6Edf2Ug7veSJ2STXjyMgbGPLSGKnhEQdTKePNne'
        )
      AND block_timestamp >= TIMESTAMP '2025-07-01'
      AND mint IN ('So11111111111111111111111111111111111111111')
      AND amount >= 0.5 --transactions must be larger in size than 0.5 SOL to be considered legitamate 
),

daily_sol_spent AS (
    SELECT
        block_date AS date,
        SUM(sol_amount) AS daily_spent_sol
    FROM pumpfun_buybacks
    GROUP BY block_date
),


-- Step 3: Daily SUM of PUMP received
daily_pump_received AS (
    SELECT 
        b.block_timestamp::date AS date,
        SUM(b.balance - b.pre_balance) AS daily_received_pump
    FROM {{ source("SOLANA_FLIPSIDE", "fact_token_balances") }} b
    WHERE b.account_address IN (
        'Cz2xubgPSvqGqdxCL5ri4y9FTtBDLJNXQhhj2muw8kbt',
        'DcfE9eSJvbuqryPrFHetVxgKEAJLvb1N2yMK65bLHTBs'
    )
      AND b.block_timestamp >= TIMESTAMP '2025-07-01'
      AND b.balance - b.pre_balance > 0
      AND b.succeeded = true
    GROUP BY 1
),

-- Step 4: Join and compute cumulative sums
combined AS (
    SELECT 
        COALESCE(p.date, s.date) AS date,
        s.daily_spent_sol,
        p.daily_received_pump
    FROM daily_sol_spent s
    FULL OUTER JOIN daily_pump_received p ON s.date = p.date
),

-- Step 5: Add cumulative sums
final AS (
    SELECT 
        date,
        daily_received_pump,
        SUM(daily_received_pump) OVER (ORDER BY date) AS cumulative_received,
        daily_spent_sol,
        SUM(daily_spent_sol) OVER (ORDER BY date) AS cumulative_spent,
        daily_spent_sol * price as revenue
    FROM combined
    left join {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly')}}
        ON date_trunc('hour', date) = hour and token_address = 'So11111111111111111111111111111111111111112'
    
)

SELECT * FROM final
ORDER BY date
    