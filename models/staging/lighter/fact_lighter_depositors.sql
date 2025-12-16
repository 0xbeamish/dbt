{{
    config(
        materialized="table",
        snowflake_warehouse="LIGHTER"
    )
}}


WITH decoded AS (                       
    SELECT
        CAST(block_timestamp AS DATE) AS deposit_date,
        LOWER(
            '0x' || RIGHT(
                SUBSTR(data, 67, 64), 
                40                   
            )
        ) AS deposit_wallet
    FROM {{ source("ETHEREUM_FLIPSIDE", "fact_event_logs") }}
    WHERE contract_address = LOWER('0x3b4d794a66304f130a4db8f2551b0070dfcf5ca7')
      AND topic_0 IN 
        ('0x15dce32b28da4e9abe948d3acb53e6764159ef75b454aa1030604232a8d366bb', 
        '0x493c3b8240368e8343bcd42cac5f4b8b161c06d061710e542a72f06a40ddd9d1')
),
first_deposit_per_wallet AS (           
    SELECT
        deposit_wallet,
        MIN(deposit_date) AS first_day
    FROM decoded
    GROUP BY deposit_wallet
),
daily_new AS (                     
    SELECT
        first_day AS day,
        COUNT(*) AS new_users
    FROM first_deposit_per_wallet
    GROUP BY first_day
)
SELECT 
    day as date,
    new_users
FROM daily_new
ORDER BY day