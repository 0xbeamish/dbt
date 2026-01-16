{{
    config(
        materialized='table',
        snowflake_warehouse='BAGS',
    )
}}

with bags_tokens as (
    select distinct mint_address
    from {{ ref('fact_bags_coins_minted') }}
)

select
    block_timestamp::date as date,
    count(distinct swapper) as dau,
    count(distinct tx_id) as txns
from {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }}
where program_id = 'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN'
    and (
        swap_from_mint in (select mint_address from bags_tokens)
        or swap_to_mint in (select mint_address from bags_tokens)
    )
group by 1
