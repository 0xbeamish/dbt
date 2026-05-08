{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_native_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_NEAR_LARGE', 'NEXTGEN_NEAR_2XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_near_native_transfers", false),
    database="BRONZE",
    schema="NEAR",
    group="near"
) }}

{# Bronze layer: Native NEAR transfers extracted from EZ_ACTIONS
   (ACTION_NAME='Transfer').

   SUCCESS FILTER: EZ_ACTIONS has no TRANSFER_ACTION column (that lives on
   FACT_TOKEN_TRANSFERS). Successful value-moving Transfers are gated by
   tx_succeeded AND receipt_succeeded, and we drop no-op rows where the
   ACTION_DATA:deposit yoctoNEAR amount is null/zero.

   AMOUNT: ACTION_DATA:deposit is a stringified bigint in yoctoNEAR.
     - Bronze exposes `amount` as FLOAT NEAR (/ 1e24) for Gold consumption.
     - Raw yoctoNEAR NUMBER(38,0) echoed in additional_chain_metadata.amount_yocto.

   META-TX METADATA (delegate): IS_DELEGATED=true means the transfer was
   submitted via a Delegate meta-transaction. In that case, TX_SIGNER is the
   relayer (not the true initiator). We pack is_delegated, receipt_predecessor_id,
   receipt_signer_id into additional_chain_metadata so downstream classification
   can resolve the true P2P origin without re-reading EZ_ACTIONS.

   EVENT_INDEX SEMANTICS — RECEIPT-GRAIN, NOT TX-GRAIN: NEAR's parallel-
   execution model fans a single transaction across many receipts, and
   EZ_ACTIONS.action_index is unique *within a receipt*, not within a
   transaction. We carry it through unchanged: bronze.event_index ==
   source action_index. (tx_hash, event_index) is therefore NOT unique on
   NEAR — a tx that spawned N receipts each emitting a Transfer at
   action_index=0 produces N rows colliding on (tx_hash, event_index),
   which is the correct receipt-grain truth.

   Source IS unique at the receipt-grain key — Flipside exposes ACTIONS_ID
   (a SHA-256 surrogate over (tx_hash, receipt_id, action_index)) as the
   row PK on EZ_ACTIONS. We surface it as `source_unique_id`, and that's
   the column the dbt unique tests assert on. Per Chris's late-window-
   dedupe principle: the source IS unique on its natural key; we consume
   the source-true key instead of synthesizing one (no row_number()
   over (tx_hash) here — that would invent a tx-grain identity NEAR's
   protocol doesn't have).

   CROSS-VM ANALYST NOTE: EVM/MoveVM/SVM all carry tx-unique event_index
   (log_index / per-tx event_index). NEAR diverges by design — joins on
   (tx_hash, event_index) will NOT yield 1:1 cardinality on NEAR; analysts
   should join on source_unique_id for receipt-grain correctness, or on
   tx_hash + receipt_id when receipt-resolution matters. Receipt_id is
   pinned in additional_chain_metadata for that purpose.

   self-transfers (predecessor == receiver) are NOT excluded at Bronze; they're
   rare for Transfer actions and can be filtered downstream if needed. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'near'
        and is_current = true
),

raw_nt as (
    select * from {{ ref("raw_near_native_transfers") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
        and tx_succeeded = true
        and receipt_succeeded = true
)

select
    r.block_timestamp,
    r.block_timestamp::date                                  as block_date,
    r.block_id                                               as block_number,
    r.tx_hash                                                as transaction_hash,
    {#- Receipt-grain action_index — NOT tx-unique on NEAR. See header for
        the receipt-fanout rationale; source_unique_id is the natural key. -#}
    r.action_index                                           as event_index,
    {#- Sender: receipt_predecessor_id is the account that dispatched the receipt
        (truer "from" than tx_signer, which can be a relayer under Delegate). -#}
    r.receipt_predecessor_id                                 as from_address,
    r.receipt_receiver_id                                    as to_address,
    {#- Deposit field holds yoctoNEAR as a stringified bigint. -#}
    (
      try_to_number(r.action_data:deposit::varchar, 38, 0)
      / 1e24
    )::float                                                 as amount,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside'                                               as source_system,
    r.actions_id                                             as source_unique_id,
    object_construct(
        'amount_yocto',             try_to_number(r.action_data:deposit::varchar, 38, 0),
        'receipt_id',               r.receipt_id,
        'receipt_signer_id',        r.receipt_signer_id,
        'tx_signer',                r.tx_signer,
        'tx_receiver',              r.tx_receiver,
        'is_delegated',             r.is_delegated,
        'action_gas_price',         r.action_gas_price,
        'receipt_gas_burnt',        r.receipt_gas_burnt,
        'from_address_format',      case
                                      when r.receipt_predecessor_id rlike '^[0-9a-f]{64}$' then 'implicit_hex'
                                      when r.receipt_predecessor_id is not null            then 'named'
                                      else null
                                    end,
        'to_address_format',        case
                                      when r.receipt_receiver_id rlike '^[0-9a-f]{64}$' then 'implicit_hex'
                                      when r.receipt_receiver_id is not null            then 'named'
                                      else null
                                    end
    )::variant                                               as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.receipt_predecessor_id, ''),
        coalesce(r.receipt_receiver_id, ''),
        coalesce(r.action_data:deposit::varchar, ''),
        coalesce(r.is_delegated::varchar, ''),
        coalesce(r.tx_signer, '')
    ))                                                       as source_row_hash,
    current_timestamp::timestamp_ntz                         as ingested_at,
    current_timestamp::timestamp_ntz                         as updated_at
from raw_nt r
cross join chain_assignment c
where try_to_number(r.action_data:deposit::varchar, 38, 0) > 0
