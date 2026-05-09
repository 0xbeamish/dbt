{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transfers",
    materialized="incremental",
    unique_key="fact_transfers_id",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    merge_exclude_columns=["fact_transfers_id", "ingested_at"],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="RAW",
    schema="APTOS"
) }}

{# RAW layer: Extract all columns AS-IS from APTOS_FLIPSIDE.CORE.FACT_TRANSFERS
   - Leg-level table: one row per DepositEvent / WithdrawEvent, not per transfer
   - TRANSFER_EVENT enum: 'DepositEvent' | 'WithdrawEvent' only
   - AMOUNT is RAW INTEGER — Bronze divides by pow(10, DIM_TOKENS.DECIMALS)
   - TOKEN_ADDRESS joins to DIM_TOKENS.TOKEN_ADDRESS
   - IS_FUNGIBLE=TRUE for coin/fungible-asset transfers (our focus)
   - CREATION_NUMBER populated for legacy coin module; null for new fungible-asset module
   - Filter BLOCK_TIMESTAMP >= '2022-10-01' (epoch-0 sentinels)
#}

with source_data as (
    select
        block_number::number(38,0) as block_number,
        block_timestamp::timestamp_ntz as block_timestamp,
        tx_hash::varchar as tx_hash,
        version::number(38,0) as version,
        success::boolean as success,
        event_index::number(38,0) as event_index,
        creation_number::number(38,0) as creation_number,
        transfer_event::varchar as transfer_event,
        account_address::varchar as account_address,
        amount::number(38,0) as amount,
        token_address::varchar as token_address,
        is_fungible::boolean as is_fungible,
        store_address::varchar as store_address,
        fact_transfers_id::varchar as fact_transfers_id,
        inserted_timestamp::timestamp_ntz as inserted_timestamp,
        modified_timestamp::timestamp_ntz as modified_timestamp,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("APTOS_FLIPSIDE", "FACT_TRANSFERS") }}
    where block_timestamp >= '2022-10-01'
      -- IS_FUNGIBLE=TRUE filter per RAW layer comment: "for coin/fungible-asset
      -- transfers (our focus)". Mirrors SVM precedent of filtering at the
      -- earliest layer that knows the semantic — keeps Bronze/Gold simpler
      -- and prevents NFT rows from sneaking into the fungible pipeline.
      and is_fungible = TRUE
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
