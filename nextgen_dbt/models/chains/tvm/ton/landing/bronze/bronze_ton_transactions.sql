{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_TON_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TON_XL', 'NEXTGEN_TON_2XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_ton_transactions", false),
    database="BRONZE",
    schema="TON",
    group="ton"
) }}

{# Bronze layer: All TON transactions — no filter (needed for fundamentals).
   Largest Bronze table by volume (~3.3B rows). XL incremental / 2XL full
   refresh — AVRO variant extraction on 25+ fields is the dominant cost.

   Fee breakdown is converted from nanoTON to TON at this layer
   (amount / 1e9 with NUMBER(38,18) precision — NOT ::float). The top-level
   `fee` exposes the total; per-phase breakdowns live in additional_chain_metadata
   so the Gold schema stays lean.

   SELF-TRANSFER / SELF-TX semantics: irrelevant for TON tx fact — each row is
   one tx on one account. tick_tock (system) and ord (user) both surfaced.

   ADDRESS CASE: `account` is workchain:hex-upper (case-preserve). No lowering.

   tx_succeeded = NOT aborted; the legacy model uses the same convention. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ton'
        and is_current = true
),

raw_txns as (
    select * from {{ ref("raw_ton_transactions") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_timestamp::date                         as block_date,
    r.seqno                                         as block_number,
    r.tx_hash                                       as transaction_hash,
    r.account                                       as transaction_account,
    r.lt                                            as tx_lt,
    (r.total_fees_nano / pow(10, 9))::number(38,18) as fee,
    (not r.aborted)                                 as succeeded,
    r.descr,
    r.orig_status,
    r.end_status,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'ton_index'                                     as source_system,
    r.tx_hash                                       as source_unique_id,
    object_construct(
        'workchain',              r.workchain,
        'shard',                  r.shard,
        'mc_block_seqno',         r.mc_block_seqno,
        'storage_fees_nano',      r.storage_fees_nano,
        'compute_gas_fees_nano',  r.compute_gas_fees_nano,
        'action_fees_nano',       r.action_fees_nano,
        'fwd_fees_nano',          r.fwd_fees_nano,
        'compute_success',        r.compute_success,
        'action_success',         r.action_success,
        'account_code_hash',      r.account_code_hash,
        'prev_trans_hash',        r.prev_trans_hash,
        'prev_trans_lt',          r.prev_trans_lt,
        'trace_id',               r.trace_id
    )::variant                                      as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.account, ''),
        coalesce(r.lt::varchar, ''),
        coalesce(r.total_fees_nano::varchar, ''),
        coalesce(r.aborted::varchar, ''),
        coalesce(r.descr, ''),
        coalesce(r.orig_status, ''),
        coalesce(r.end_status, '')
    ))                                              as source_row_hash,
    current_timestamp::timestamp_ntz                as ingested_at,
    current_timestamp::timestamp_ntz                as updated_at
from raw_txns r
cross join chain_assignment c
