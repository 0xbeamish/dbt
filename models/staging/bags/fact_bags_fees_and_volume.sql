{{ 
    config(
        materialized='table',
        snowflake_warehouse='BAGS'
    ) 
}}

with latest as (
    select
        extraction_date,
        source_json
    from {{ source('PROD_LANDING', 'raw_bags_fees_and_volume') }}
    qualify row_number() over (order by extraction_date desc) = 1
),

raw_fees as (
    select
        to_date(split_part(f.value:date::string, ' ', 1)) as fee_date,
        f.value:quote_mint::string as quote_mint,
        to_number(f.value:total_trading_fees::string) as total_trading_fees,
        to_number(f.value:total_protocol_fees::string) as total_protocol_fees,
        to_number(f.value:total_referral_fees::string) as total_referral_fees,
        to_number(f.value:total_volume::string) as total_volume
    from latest l,
         lateral flatten(input => parse_json(l.source_json)) f
),

sol_prices as (
    select
        date as price_date,
        shifted_token_price_usd as price
    from {{ ref('fact_coingecko_token_date_adjusted_gold') }}
    where coingecko_id = 'solana'
)

select
    f.fee_date as date,
    (f.total_volume / 1e9) * p.price as volume_usd,
    (f.total_trading_fees / 1e9) * p.price as trading_fees_usd,
    (f.total_protocol_fees / 1e9) * p.price as protocol_fees_usd,
    (f.total_referral_fees / 1e9) * p.price as referral_fees_usd,
    ((f.total_trading_fees + f.total_protocol_fees + f.total_referral_fees) / 1e9) * p.price as total_fees_usd
from raw_fees f
left join sol_prices p
    on f.fee_date = p.price_date
where f.quote_mint = 'So11111111111111111111111111111111111111112'
