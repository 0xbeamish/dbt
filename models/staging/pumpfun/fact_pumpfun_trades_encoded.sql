
{{
    config(
        materialized="incremental",
        snowflake_warehouse="PUMPFUN",
        alias="fact_pumpfun_trades_encoded",
        incremental_strategy="merge",
        unique_key=['ez_swaps_id'],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        full_refresh=var("full_refresh", false),
    )
}}

{% set backfill_date = var("backfill_date", None) %}

--collect inner Anchor CPI events based on encoded CPI instruction data from new IDL (after May 11 2025)
WITH inner_event_with_data as (
    SELECT 
        *,
        instruction:data::STRING as encoded_data,
        CASE 
            WHEN inner_index is null THEN ROW_NUMBER() OVER (PARTITION BY tx_id ORDER BY (instruction_index * 1000))
            WHEN inner_index is not null THEN ROW_NUMBER() OVER (PARTITION BY tx_id ORDER BY (instruction_index * 1000 + inner_index))
        END AS event_number,
        CONCAT(tx_id,'-',event_number, '-pump.fun') AS log_id
    FROM {{ source('SOLANA_FLIPSIDE', 'fact_events_inner') }}
    WHERE (program_id = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P')
    AND (
        (substr(encoded_data, 0, 9) IN ('2zjR1PvPv', '2w2Yw47Qf'))
        OR
        (substr(encoded_data, 0, 9) IN ('5jRcjdixR', 'AJTQ2h9DX', '5eVwnpSsk', '244PPAPdR', 'PSwAUEdYw', 'i43WeUBGK', '6CKGW8fUn')
         AND block_timestamp::date > '2026-02-11')
        OR
        (substr(encoded_data, 0, 9) IN ('3XtPyZTcg', 'aHBC172jt', 'DEbhLzAqA')
         AND block_timestamp::date > '2026-04-28')
    )
    AND block_timestamp::date > '2025-05-11'
    {% if is_incremental() %}
    and block_timestamp::date > (select dateadd(day, -3, max(block_timestamp::date)) from {{ this }})
    {% endif %}
), ez_dex_swaps_encoded_fees as (
    SELECT
        dex_swaps.*,
        inner_events.encoded_data
    FROM {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }} as dex_swaps
    LEFT JOIN inner_event_with_data as inner_events
        ON dex_swaps._log_id = inner_events.log_id
    WHERE dex_swaps.program_id = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P'
    AND dex_swaps.block_timestamp::date > '2025-05-11'
    {% if is_incremental() %}
    and dex_swaps.block_timestamp::date > (select dateadd(day, -3, max(block_timestamp::date)) from {{ this }})
    {% endif %}
) 

select
    swap_program,
    block_id,
    block_timestamp,
    tx_id,
    program_id,
    swapper,
    swap_from_mint,
    swap_from_symbol,
    swap_from_amount,
    swap_from_amount_usd,
    swap_to_mint,
    swap_to_symbol,
    swap_to_amount,
    swap_to_amount_usd,
    _log_id,
    inserted_timestamp,
    modified_timestamp,
    ez_swaps_id,
    encoded_data
from ez_dex_swaps_encoded_fees

