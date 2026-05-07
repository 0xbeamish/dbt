{{
    config(
        materialized="table",
        snowflake_warehouse="GMX",
    )
}}

with arbitrum_markets as (
    select
        dateadd('day', -1, extraction_date::date) as date,
        'arbitrum' as chain,
        lower(value:indexToken::string) as token_address,
        try_to_number(value:openInterestLong::string) / 1e30 as open_interest_long,
        try_to_number(value:openInterestShort::string) / 1e30 as open_interest_short
    from {{ source('PROD_LANDING', 'raw_gmx_arbitrum_markets_info') }},
        lateral flatten(input => parse_json(source_json):markets)
),
avalanche_markets as (
    select
        dateadd('day', -1, extraction_date::date) as date,
        'avalanche' as chain,
        lower(value:indexToken::string) as token_address,
        try_to_number(value:openInterestLong::string) / 1e30 as open_interest_long,
        try_to_number(value:openInterestShort::string) / 1e30 as open_interest_short
    from {{ source('PROD_LANDING', 'raw_gmx_avalanche_markets_info') }},
        lateral flatten(input => parse_json(source_json):markets)
),
markets as (
    select * from arbitrum_markets
    union all
    select * from avalanche_markets
),
tokens as (
    select 'arbitrum' as chain, lower(address) as token_address, upper(symbol) as token
    from {{ ref('fact_gmx_v2_arbitrum_tokens') }}
    union all
    select 'avalanche' as chain, lower(address) as token_address, upper(symbol) as token
    from {{ ref('fact_gmx_v2_avalanche_tokens') }}
)

select
    markets.date,
    markets.chain,
    markets.token_address,
    coalesce(tokens.token, upper(markets.token_address)) as token,
    sum(coalesce(markets.open_interest_long, 0) + coalesce(markets.open_interest_short, 0)) as open_interest
from markets
left join tokens
    on tokens.chain = markets.chain
    and tokens.token_address = markets.token_address
where markets.token_address is not null
group by 1, 2, 3, 4
