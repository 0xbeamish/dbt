{{
    config(
        materialized="table",
        snowflake_warehouse="EDGEX",
    )
}}

with
    volume_and_fees_by_chain_and_symbol as (
        select
            date_trunc('day', block_timestamp) as date
            , source_chain
            , destination_chain
            , 'Stablecoin' as category
            , 'usdc' as symbol
            , amount as amount_usd
        from {{ ref("fact_edgex_transfers") }} t
    )

select
    date,
    'edgex' as app,
    source_chain,
    destination_chain,
    category,
    symbol,
    coalesce(sum(amount_usd), 0) as amount_usd,
    null as fee_usd
from volume_and_fees_by_chain_and_symbol
group by 1, 2, 3, 4, 5, 6
order by date asc, source_chain asc
