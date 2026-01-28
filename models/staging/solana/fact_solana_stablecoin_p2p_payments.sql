{{
    config(
        materialized="incremental",
        unique_key=["date", "application"],
    )
}}

-- Sling Money P2P payments: transfers of Sling Money token (USDS)
-- Source: ez_solana_token_transfers (uses block_timestamp, no pre-computed date column)
-- Start date 2024-03-01: Sling Money launch date on Solana
select
    block_timestamp::date as date,
    'sling_money' as application,
    'p2p' as payment_type,
    sum(amount_usd) as amount
from {{ ref('ez_solana_token_transfers') }}
where lower(token_address) = lower('HVbpJAQGNpkgBaYBZQBR1t7yFdvaYVp2vCQQfKKEN4tM')
    {% if is_incremental() %}
    and block_timestamp >= (select max(date)::timestamp from {{ this }})
    {% else %}
    and block_timestamp >= '2024-03-01'::timestamp
    {% endif %}
group by 1

union all

-- PayPal P2P payments: PYUSD transfers from PayPal hot wallet
-- Source: fact_solana_p2p_stablecoin_transfers (uses block_timestamp)
-- Filter amount < $500: Best estimate threshold to isolate P2P transfers from institutional/business transactions
-- Start date 2024-01-01: PYUSD availability on Solana
select
    block_timestamp::date as date,
    'paypal' as application,
    'p2p' as payment_type,
    sum(amount) as amount
from {{ ref('fact_solana_p2p_stablecoin_transfers') }}
where lower(from_address) = lower('fr6yQkDmWy6R6pecbUsxXaw6EvRJznZ2HsK5frQgud8')
    and amount < 500
    and lower(token_address) = lower('2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo')
    {% if is_incremental() %}
    and block_timestamp >= (select max(date)::timestamp from {{ this }})
    {% else %}
    and block_timestamp >= '2024-01-01'::timestamp
    {% endif %}
group by 1, 2, 3
