{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_ripple_transactions", false),
    snowflake_warehouse='NEXTGEN_RIPPLE_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_RIPPLE_XL', 'NEXTGEN_RIPPLE_2XL')],
    database="BRONZE",
    schema="RIPPLE",
    group="ripple"
) }}

{# Bronze layer: All XRPL transactions — no filter (needed for fundamentals
   parity with legacy fact_ripple_fundamental_metrics).

   NORMALIZATION:
     - DATETIME is the canonical block_timestamp (Sonarverse-provided, ledger
       close time). TIMESTAMP (unix seconds) kept in additional_chain_metadata
       for audit.
     - FEE already XRP-denominated (Sonarverse); passes through as float.
     - SOURCE_FEE is drops (10^-6 XRP); kept for precision parity.
     - Composite PK across artemis_chain_id + block_date (UNION ALL grain);
       uniqueness within a chain enforced by (block_date, transaction_hash).
     - MEMOS, SIGNERS, EXTRA_TRANSACTION_FIELDS, SOURCE_TAG, SIGNING_PUB_KEY,
       TICKET_SEQUENCE, ACCOUNT_TRANSACTION_ID, LAST_LEDGER_SEQUENCE,
       TXN_SIGNATURE — all packed into additional_chain_metadata per plan.
     - source_row_hash EXCLUDES DATE_CREATED / DATE_UPDATED per
       feedback_hash_exclude_timestamps. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ripple'
      and is_current = true
),

raw_txns as (
    select *
    from {{ ref("raw_ripple_transactions") }}
    where {{ build_date_cte_filter(date_column='datetime', lookback_days=lookback_days) }}
)

select
    r.datetime                              as block_timestamp,
    r.datetime::date                        as block_date,
    r.ledger_index                          as block_number,
    r.transaction_hash                      as transaction_hash,
    r.transaction_index                     as transaction_index,
    r.transaction_type                      as transaction_type,
    r.account                               as account,
    r.fee                                   as fee,
    r.source_fee                            as source_fee,
    r.usd_fee                               as usd_fee,
    r.success                               as succeeded,
    r.transaction_result                    as transaction_result,
    r.flags                                 as flags,
    r.sequence                              as sequence,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'sonarx' as source_system,
    r.transaction_hash                      as source_unique_id,
    object_construct_keep_null(
        'ledger_hash',              r.ledger_hash,
        'timestamp_unix',           r.timestamp,
        'last_ledger_sequence',     r.last_ledger_sequence,
        'account_transaction_id',   r.account_transaction_id,
        'signing_pub_key',          r.signing_pub_key,
        'ticket_sequence',          r.ticket_sequence,
        'txn_signature',            r.txn_signature,
        'source_tag',               r.source_tag,
        'memos',                    r.memos,
        'signers',                  r.signers,
        'delivered_amount',         r.delivered_amount,
        'extra_transaction_fields', r.extra_transaction_fields
    )::variant                              as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.transaction_hash, ''),
        coalesce(r.transaction_type, ''),
        coalesce(r.account, ''),
        coalesce(r.fee::varchar, ''),
        coalesce(r.source_fee::varchar, ''),
        coalesce(r.usd_fee::varchar, ''),
        coalesce(r.success::varchar, ''),
        coalesce(r.transaction_result, ''),
        coalesce(r.flags::varchar, ''),
        coalesce(r.sequence::varchar, ''),
        coalesce(r.ledger_index::varchar, ''),
        coalesce(r.transaction_index::varchar, ''),
        coalesce(r.delivered_amount::varchar, '')
    )) as source_row_hash,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_txns r
cross join chain_assignment c
