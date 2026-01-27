{% macro get_daily_token_prices_for_chain(chain, dune_24hr_volume_threshold=0) %}

-- This macro gets prices for assets on a single chain, abstracting away the source of the data.

-- We currently aggregate Coingecko and Dune data.
-- At the time of writing there are 12,049 tokens covered by Coingecko but not covered by Dune.
-- At the time of writing there are 1.2M tokens covered by Dune and not by Coingecko.

with dune_prices as (
    -- TODO add logic for realtime data but Dune data lands about 30 hours late
    select
        CONVERT_TIMEZONE('UTC', timestamp)::date as date -- Will return the date at midnight UTC.
        , '{{ chain }}' as chain
        , contract_address_hex as contract_address
        , decimals
        , symbol
        , price
    from {{ source("DUNE_PRICES", "day")}}
    where lower(blockchain) = lower('{{ chain }}')
    and volume > {{ dune_24hr_volume_threshold }}
)
, coingecko_prices as (
    -- Same logic as get_multiple_coingecko_price_with_latest macro
    with chain_prices as (
        select date as date, contract_address, decimals, symbol, shifted_token_price_usd as price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on coingecko_id = coingecko_token_id
        where
            chain = '{{ chain }}'
            and date < dateadd(day, -1, to_date(sysdate()))
        union
        select dateadd('day', -1, to_date(sysdate())) as date, contract_address, decimals, symbol, token_current_price as price
        from {{ ref("fact_coingecko_token_realtime_data") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on token_id = coingecko_token_id
        where chain = '{{ chain }}'
        union
        select to_date(sysdate()) as date, contract_address, decimals, symbol, token_current_price as price
        from {{ ref("fact_coingecko_token_realtime_data") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on token_id = coingecko_token_id
        where chain = '{{ chain }}'
    )
    select
        date,
        '{{ chain }}' as chain,
        contract_address,
        max(decimals) as decimals,
        max(symbol) as symbol,
        max(price) as price
    from chain_prices
    group by date, contract_address

)
, unioned_prices as (
    select * from dune_prices
    union all
    select * from coingecko_prices
)
select
    date
    , chain
    , contract_address
    , avg(decimals) as decimals
    , max(symbol) as symbol
    , avg(price) as price
from unioned_prices
GROUP BY 1,2,3

{% endmacro %}
