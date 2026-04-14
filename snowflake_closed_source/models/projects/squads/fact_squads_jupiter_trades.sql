{{config(materialized="incremental", unique_key=['transaction_hash', 'swap_index', 'index', 'inner_index'], snowflake_warehouse="ANALYTICS_XL")}}

select 
    block_timestamp
    , tx_id as transaction_hash
    , coalesce(index, -1) as index
    , coalesce(inner_index, -1) as inner_index
    , coalesce(swap_index, -1) as swap_index
    , succeeded
    , swapper as user_address
    , swap_from_mint as token_in_address
    , in_token.symbol as token_in_symbol
    , swap_from_amount as token_in_amount_native
    , swap_to_mint as token_out_address
    , out_token.symbol as token_out_symbol
    , swap_to_amount as token_out_amount_native
    , jup.program_id
    , is_dca_swap
    , dca_requester
    , is_limit_swap
    , limit_requester
    , account_address
    , product
    , sqds.program_id as squads_program_id
from {{ source('SOLANA_FLIPSIDE_DEFI', 'fact_swaps_jupiter_summary') }} jup
inner join {{ref('dim_squads_address_tags')}} sqds on vault_address = swapper
left join pc_dbt_db.prod.dim_coingecko_token_map in_token on
    lower(swap_from_mint) = lower(in_token.contract_address) and in_token.chain = 'solana'
left join pc_dbt_db.prod.dim_coingecko_token_map out_token on
    lower(swap_to_mint) = lower(out_token.contract_address) and out_token.chain = 'solana'
{% if is_incremental() %}
    where block_timestamp > (select DATEADD(day, -3, max(block_timestamp)) from {{ this }})
{% endif %}