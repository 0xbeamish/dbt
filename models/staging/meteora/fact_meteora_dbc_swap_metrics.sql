{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}

SELECT
    block_timestamp::date as date,
    count(distinct swapper) as unique_traders, 
    count(distinct tx_id) as number_of_swaps,
    sum(swap_from_amount_usd) as amount_in_usd,
    sum(swap_to_amount_usd) as amount_out_usd,
    count(
        distinct concat(swap_to_symbol,'-',swap_from_symbol)
    ) as pairs_traded,
    sum(coalesce(swap_to_amount_usd, swap_from_amount_usd)) as trading_volume 
FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
WHERE program_id = 'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN'
group by 1