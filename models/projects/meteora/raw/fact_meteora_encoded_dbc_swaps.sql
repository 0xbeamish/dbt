
{{
    config(
        materialized='incremental',
        snowflake_warehouse='METEORA',
        database='RESULTS',
        schema='EZ_METRICS_RAW',
        unique_key=['block_timestamp', '_log_id'],
        event_time='block_timestamp'
    )
 }}
WITH log_id_add_query as (
    SELECT
        tx_id
        , instruction
        , instruction:data::STRING as encoded_data
        , instruction:accounts[0]::STRING as event_authority
        , ROW_NUMBER() OVER (PARTITION BY tx_id ORDER BY (instruction_index * 1000 + inner_index)) as event_number
        , CONCAT(tx_id,'-',event_number,'-meteora bonding') AS log_id
    FROM {{source('SOLANA_FLIPSIDE', 'fact_events_inner')}}
    WHERE program_id = 'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN'
    {% if is_incremental() %}
        and block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% else %}
        and block_timestamp >= '2025-04-23'
    {% endif %}
    and substr(encoded_data, 0, 9) = '2ioXo9nkA'
), ez_dex_swaps_encoded_fees as (
    SELECT
        dex_swaps.*,
        inner_events.encoded_data
    FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }} dex_swaps
    LEFT JOIN log_id_add_query inner_events
        ON dex_swaps._log_id = inner_events.log_id
    WHERE program_id = 'dbcij3LWUppWqq96dh6gJWwBifmcGfLSB5D4DuSMaqN'
    and encoded_data is not null
    {% if is_incremental() %}
        and block_timestamp > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
    {% endif %}
)
select
    max_by(swap_program, block_timestamp) as swap_program
    , max_by(block_id, block_timestamp) as block_id
    , block_timestamp
    , max_by(tx_id, block_timestamp) as tx_id
    , max_by(program_id, block_timestamp) as program_id
    , max_by(swapper, block_timestamp) as swapper
    , max_by(swap_from_mint, block_timestamp) as swap_from_mint
    , max_by(swap_from_symbol, block_timestamp) as swap_from_symbol
    , max_by(swap_from_amount, block_timestamp) as swap_from_amount
    , max_by(swap_from_amount_usd, block_timestamp) as swap_from_amount_usd
    , max_by(swap_to_mint, block_timestamp) as swap_to_mint
    , max_by(swap_to_symbol, block_timestamp) as swap_to_symbol
    , max_by(swap_to_amount_usd, block_timestamp) as swap_to_amount_usd
    ,  _log_id
    , max_by(inserted_timestamp, block_timestamp) as inserted_timestamp
    , max_by(modified_timestamp, block_timestamp) as modified_timestamp
    , max_by(ez_swaps_id, block_timestamp) as ez_swaps_id
    , max_by(swap_from_is_verified, block_timestamp) as swap_from_is_verified
    , max_by(swap_to_is_verified, block_timestamp) as swap_to_is_verified
    , max_by(encoded_data, block_timestamp) as encoded_data
from ez_dex_swaps_encoded_fees
group by block_timestamp, _log_id
