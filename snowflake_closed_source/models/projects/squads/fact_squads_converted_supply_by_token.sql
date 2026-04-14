{{config(materialized="table", snowflake_warehouse="SQUADS")}}

select 
    block_timestamp::date as date
    , coalesce(
        token_in_symbol
        , left(token_in_address, 3) || '...' || right(token_in_address, 3)
        , 'Unknown'
    ) as token
    , sum(token_out_amount_native) as converted_usdc_supply
from {{ref("fact_squads_jupiter_trades")}}
where token_out_address = 'EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'
group by 1, 2