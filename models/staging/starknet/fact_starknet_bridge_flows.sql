{{
    config(
        materialized='table',
        snowflake_warehouse='STARKNET',
    )
}}

with
    price as ({{ get_multiple_coingecko_price_with_latest('ethereum') }})
    , volume_and_fees_by_chain_and_symbol as (
        select
            date_trunc('day', t.block_timestamp) as date
            , source_chain
            , destination_chain
            , case when contains(lower(t.token_address), 'usd') then 'Stablecoin' else 'Token' end as category
            , p.symbol
            , coalesce((amount / power(10, p.decimals)) * price, 0) as amount_usd
        from {{ ref("fact_starknet_bridge_transfers") }} t
        left join
            price p
            on date_trunc('day', t.block_timestamp) = p.date
            and lower(t.token_address) = lower(p.contract_address)
    )
select
    date,
    'starknet' as app,
    source_chain,
    destination_chain,
    category,
    symbol,
    sum(coalesce(amount_usd, 0)) as amount_usd,
    null as fee_usd
from volume_and_fees_by_chain_and_symbol
group by 1, 2, 3, 4, 5, 6
order by date asc, source_chain asc
