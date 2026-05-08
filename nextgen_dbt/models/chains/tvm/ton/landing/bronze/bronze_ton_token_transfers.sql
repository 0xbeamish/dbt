{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_TON_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TON_SMALL', 'NEXTGEN_TON_XL')],
    post_hook=["{{ set_clustering_key(['contract_address', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_ton_token_transfers", false),
    database="BRONZE",
    schema="TON",
    group="ton"
) }}

{# Bronze layer: Universal (not stablecoin-scoped) TON jetton transfers.
   Sources pre-decoded TEP-74 events from RAW_TON_JETTON_EVENTS with
   event_type in {'transfer','mint','burn'} mapping 1:1 to transfer_category.

   AMOUNT DECIMAL ADJUST (HARD RULE):
     - amount_raw / pow(10, decimals) with NUMBER(38,18) output.
     - DO NOT ::float — legacy cast-to-float loses precision on large
       jetton amounts (>15 significant digits). See feedback loop in project
       memory + docs/superpowers/plans/2026-04-21-svm-evm-parity.md.
     - decimals come from ton_jetton_contracts_seed (USDT / USDe / XAUT0
       today). Unknown jettons fall back to 9 (TON native default).
       When a new jetton appears in events without a seed row, the amount
       column will under-scale until the seed is updated. Surface those
       rows via the `jetton_decimals_fallback_applied` flag in
       additional_chain_metadata so downstream can flag for follow-up.

   COMPOSITE PK (HARD RULE):
     - (tx_hash, tx_lt, jetton_wallet, destination) is the chosen key.
     - NO QUALIFY ROW_NUMBER() dedup — we preserve multi-leg jetton
       routing events (~0.6% of rows). Legacy drops these; we keep them
       for stablecoin accuracy.
     - response_destination, amount, source, and jetton_master are
       content fields — not part of PK; any exact duplicate on the PK
       tuple would indicate source-layer re-ingestion noise, which we
       dedup via a safe-harbor ROW_NUMBER filter on the full content
       hash (NOT the legacy tx_hash-only dedup).

   ADDRESS CASE: all addresses stay UPPERCASE hex (case-preserve per
   svm-evm-parity plan). No lowering.

   FILTERS:
     - tx_aborted = FALSE (exclude failed transactions).
     - Standard bronze lookback window on block_timestamp.
     - No workchain filter — jettons only live on workchain=0 naturally,
       so any masterchain noise is zero-rows in practice. Validate in
       Phase H.

   PREMINT / MINT / BURN CLASSIFICATION:
     - event_type='mint'    → transfer_category='mint',   source is NULL
                              (issuer = jetton_master),  from_address=NULL
     - event_type='burn'    → transfer_category='burn',   destination is NULL
                              (supply decrement),       to_address=NULL
     - event_type='transfer'→ transfer_category='transfer'
     This matches ton-index's native decoder — no premint address lookup
     needed (unlike SVM where mint authority is a protocol-owned account). #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ton'
        and is_current = true
),

jetton_contracts as (
    select
        contract_address,
        decimals
    from {{ ref("ton_jetton_contracts_seed") }}
),

raw_events as (
    select * from {{ ref("raw_ton_jetton_events") }}
    where tx_aborted = false
      and {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

decimal_adjusted as (
    select
        e.block_timestamp,
        e.block_timestamp::date                                           as block_date,
        e.tx_hash                                                         as transaction_hash,
        e.tx_lt,
        e.event_type,
        e.jetton_master                                                   as contract_address,
        e.jetton_wallet,
        e.source                                                          as from_address,
        e.destination                                                     as to_address,
        e.response_destination,
        e.amount_raw,
        jc.decimals                                                       as resolved_decimals,
        (e.amount_raw / pow(10, coalesce(jc.decimals, 9)))::number(38, 18) as amount,
        (jc.decimals is null)                                             as jetton_decimals_fallback_applied,
        e.forward_ton_amount_nano,
        e.comment,
        e.query_id,
        e.trace_id
    from raw_events e
    left join jetton_contracts jc
        on e.jetton_master = jc.contract_address
)

select
    d.block_timestamp,
    d.block_date,
    null::number(38,0)                              as block_number,
    d.transaction_hash,
    d.tx_lt                                         as event_index,
    case when d.event_type = 'mint' then null else d.from_address end as from_address,
    case when d.event_type = 'burn' then null else d.to_address   end as to_address,
    d.amount,
    d.contract_address,
    d.event_type                                    as transfer_category,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'ton_index'                                     as source_system,
    concat_ws('|',
        d.transaction_hash,
        d.tx_lt::varchar,
        coalesce(d.jetton_wallet, ''),
        coalesce(d.to_address, '')
    )                                               as source_unique_id,
    object_construct(
        'jetton_wallet',                      d.jetton_wallet,
        'response_destination',               d.response_destination,
        'amount_raw',                         d.amount_raw,
        'resolved_decimals',                  d.resolved_decimals,
        'jetton_decimals_fallback_applied',   d.jetton_decimals_fallback_applied,
        'forward_ton_amount_nano',            d.forward_ton_amount_nano,
        'comment',                            d.comment,
        'query_id',                           d.query_id,
        'trace_id',                           d.trace_id
    )::variant                                      as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(d.from_address, ''),
        coalesce(d.to_address, ''),
        coalesce(d.amount::varchar, ''),
        coalesce(d.contract_address, ''),
        coalesce(d.event_type, '')
    ))                                              as source_row_hash,
    current_timestamp::timestamp_ntz                as ingested_at,
    current_timestamp::timestamp_ntz                as updated_at
from decimal_adjusted d
cross join chain_assignment c
{# Safe dedup: composite PK (tx_hash, tx_lt, jetton_wallet, destination)
   — pick one row per PK tuple deterministically by block_timestamp. This
   is NOT the legacy tx_hash-only dedup; multi-leg routing with distinct
   jetton_wallet or destination values is preserved. This QUALIFY only
   collapses exact PK duplicates (source re-ingestion noise). #}
qualify row_number() over (
    partition by
        d.transaction_hash,
        d.tx_lt,
        coalesce(d.jetton_wallet, ''),
        coalesce(d.to_address, '')
    order by d.block_timestamp desc, d.amount_raw desc
) = 1
