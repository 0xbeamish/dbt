{{
    config(
        materialized='incremental',
        unique_key=['block_timestamp', 'owner', 'balance'],
        snowflake_warehouse='JUPITER'
    )
}}

SELECT
    block_timestamp,
    block_timestamp::DATE as date,
    owner,
    balance,
    pre_balance,
    balance - pre_balance as balance_change
FROM {{ source('SOLANA_FLIPSIDE', 'fact_token_balances') }}
WHERE mint = 'JUPyiwrYJFskUPiHa7hkeR8VUtAeFoSYbKedZNsDvCN'
  AND owner IN (
    '8gMBNeKwXaoNi9bhbVUWFt4Uc5aobL9PeYMXfYDMePE2', -- burn
    '6tZT9AUcQn4iHMH79YZEXSy55kDLQ4VbA3PMtfLVNsFX', -- buyback
    'EXJHiMkj6NRFDfhWBMKccHNwdSpCT7tdvQeRf87yHm6T', -- foundation_cold
    'FVhQ3QHvXudWSdGix2sdcG47YmrmUxRhf3KCBmiKfekf', -- foundation_hot
    '61aq585V8cR2sZBeawJFt2NPqmN7zDi1sws4KLs5xHXV', -- team_cold
    'CbU4oSFCk8SVgW23NLvb5BwctvWcZZHfxRD6HudP8gAo', -- team_hot
    'Any5gL74oUQy9Psb3goym9STaYMau4CMrTkryS37T7iz',  -- team_hot_2
    'CPZmKkAhD2wv1Z21EUZvdH8ZeSD13geAnSfyVBwcW8XK'   -- Jup DAO
  )
{% if is_incremental() %}
  AND block_timestamp > (SELECT DATEADD(day, -3, MAX(block_timestamp)) FROM {{ this }})
{% else %}
  AND block_timestamp >= '2024-01-26'::TIMESTAMP
{% endif %}