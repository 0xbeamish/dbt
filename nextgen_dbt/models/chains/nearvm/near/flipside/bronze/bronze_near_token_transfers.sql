{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_NEAR_LARGE', 'NEXTGEN_NEAR_2XL')],
    post_hook=["{{ set_clustering_key(['contract_address', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_near_token_transfers", false),
    database="BRONZE",
    schema="NEAR",
    group="near"
) }}

{# Bronze layer: All NEAR FT + native-wrapped transfers — NOT stablecoin-scoped.
   Source is Flipside FACT_TOKEN_TRANSFERS (25B+ rows, 3-day lookback).

   Decisions (approved):
     - No stablecoin filter here; scoping happens downstream in a labeled view.
     - Address format flag in additional_chain_metadata.
     - AMOUNT_UNADJ (raw integer TEXT) → NUMBER(38,0) via TRY_TO_NUMBER.
     - Decimal-adjust at Gold: Bronze exposes `amount` as FLOAT decimal-adjusted
       (amount_raw / 10^decimals), consistent with SVM pattern, while the raw
       NUMBER(38,0) is echoed in additional_chain_metadata.amount_raw for
       precision preservation.
     - transfer_category derived from TRANSFER_ACTION:
         ft_mint / near_deposit                       → 'mint'
         ft_burn / near_withdraw                      → 'burn'
         ft_transfer / ft_transfer_call / Transfer    → 'transfer'
         others                                        → 'other' (preserves source TRANSFER_ACTION)
     - INTERNAL-CREDIT FILTER (approved): rows with
         TRANSFER_TYPE='native' AND TRANSFER_ACTION='Deposit'
       are near_deposit internal credits (storage-rent style), not user-facing
       value transfers — filtered out here. FT-surface 'Deposit' variants
       (TRANSFER_TYPE='nep141') are legitimate wrap-style deposits and kept.
     - Decimals sourced from raw_near_ft_contract_metadata (deduped at RAW).
       For native NEAR rows (TRANSFER_TYPE='native'), contract_address is
       typically NULL or 'wrap.near'; decimals default to 24. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'near'
        and is_current = true
),

ft_meta as (
    select
        contract_address,
        decimals,
        symbol,
        name
    from {{ ref("raw_near_ft_contract_metadata") }}
),

raw_tt as (
    select * from {{ ref("raw_near_ft_transfers") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
        {#- Drop native-type internal credits (near_deposit rent-style). -#}
        and not (transfer_type = 'native' and transfer_action = 'Deposit')
)

select
    r.block_timestamp,
    r.block_timestamp::date                                  as block_date,
    r.block_id                                               as block_number,
    r.tx_hash                                                as transaction_hash,
    r.rn                                                     as event_index,
    r.from_address,
    r.to_address,
    {#- Decimal-adjust to FLOAT at Bronze for Gold consumption; fall back to 24
        (yoctoNEAR) when dim row is missing (typical for native-wrapped rows). -#}
    (
      try_to_number(r.amount_unadj, 38, 0)
      / pow(10, coalesce(m.decimals, 24))
    )::float                                                 as amount,
    r.contract_address,
    case
        when r.transfer_action in ('ft_mint', 'near_deposit')         then 'mint'
        when r.transfer_action in ('ft_burn', 'near_withdraw')        then 'burn'
        when r.transfer_action in ('ft_transfer', 'ft_transfer_call',
                                    'Transfer')                       then 'transfer'
        else 'other'
    end                                                      as transfer_category,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside'                                               as source_system,
    r.fact_token_transfers_id                                as source_unique_id,
    object_construct(
        'transfer_type',              r.transfer_type,
        'transfer_action',            r.transfer_action,
        'receipt_id',                 r.receipt_id,
        'receipt_succeeded',          r.receipt_succeeded,
        'amount_raw',                 try_to_number(r.amount_unadj, 38, 0),
        'decimals',                   coalesce(m.decimals, 24),
        'symbol',                     m.symbol,
        'name',                       m.name,
        'memo',                       r.memo,
        'from_address_format',        case
                                        when r.from_address rlike '^[0-9a-f]{64}$' then 'implicit_hex'
                                        when r.from_address is not null            then 'named'
                                        else null
                                      end,
        'to_address_format',          case
                                        when r.to_address rlike '^[0-9a-f]{64}$' then 'implicit_hex'
                                        when r.to_address is not null            then 'named'
                                        else null
                                      end
    )::variant                                               as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.from_address, ''),
        coalesce(r.to_address, ''),
        coalesce(r.amount_unadj, ''),
        coalesce(r.contract_address, ''),
        coalesce(r.transfer_type, ''),
        coalesce(r.transfer_action, ''),
        coalesce(r.receipt_succeeded::varchar, '')
    ))                                                       as source_row_hash,
    current_timestamp::timestamp_ntz                         as ingested_at,
    current_timestamp::timestamp_ntz                         as updated_at
from raw_tt r
left join ft_meta m
    on lower(r.contract_address) = lower(m.contract_address)
cross join chain_assignment c
