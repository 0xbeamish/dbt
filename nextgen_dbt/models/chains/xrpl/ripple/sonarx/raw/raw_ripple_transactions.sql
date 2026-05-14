{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="datetime::date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'datetime')],
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_RIPPLE_LARGE', 'NEXTGEN_RIPPLE_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="RAW",
    schema="RIPPLE",
    group="ripple"
) }}

{# RAW layer: incremental table over Sonarverse XRP share TRANSACTIONS with
   type casting only. No renaming, no row-level filtering — exact mirror of
   source schema (bounded to the incremental window). Bronze applies symbol
   hex-ASCII decode, DELIVERED_AMOUNT typed split, and drops→XRP normalization.

   Source cardinality as of 2026-04-24: ~4.38B rows, 2013-01-02 onward.

   Materialized to a table (was a view) to mirror the ethereum.flipside.raw
   pattern: bronze layers and downstream cubes no longer re-query the share on
   every run, the table survives upstream share revocation (SONARX_NOBLE
   precedent), and Snowflake micro-partition pruning can apply at this layer.

   Incremental: get_lookback_days() default = 3 days. CTE filter narrows the
   source scan; incremental_predicates opens the target window one day wider
   for safe delete+insert matching (see build_date_cte_filter docstring).
   Backfill with --vars '{"lookback_days": N}'; full bootstrap with
   --full-refresh (allow_full_refresh_chains=true), which escalates the
   warehouse to NEXTGEN_RIPPLE_XL via dynamic_warehouse_prehook.

   DELIVERED_AMOUNT stays VARIANT here — it's a union of:
     - scalar drops string (native XRP payments)
     - IOU object {currency, issuer, value} (IOU payments)
   Bronze splits into typed columns.

   MEMOS, SIGNERS, EXTRA_TRANSACTION_FIELDS stay VARIANT/OBJECT — packed into
   additional_chain_metadata at Bronze.

   DATE_CREATED / DATE_UPDATED are Sonarverse load timestamps; excluded from
   any Bronze content hash per feedback_hash_exclude_timestamps. #}

select
    ledger_index::number(38,0)                      as ledger_index,
    timestamp::number(38,0)                         as timestamp,
    datetime::timestamp_ntz(0)                      as datetime,
    ledger_hash::varchar                            as ledger_hash,
    transaction_hash::varchar                       as transaction_hash,
    transaction_index::number(38,0)                 as transaction_index,
    account::varchar                                as account,
    transaction_type::varchar                       as transaction_type,
    source_fee::number(38,0)                        as source_fee,
    fee::float                                      as fee,
    usd_fee::float                                  as usd_fee,
    sequence::number(38,0)                          as sequence,
    account_transaction_id::varchar                 as account_transaction_id,
    flags::number(38,0)                             as flags,
    last_ledger_sequence::number(38,0)              as last_ledger_sequence,
    memos::variant                                  as memos,
    signers::variant                                as signers,
    source_tag::number(38,0)                        as source_tag,
    signing_pub_key::varchar                        as signing_pub_key,
    ticket_sequence::number(38,0)                   as ticket_sequence,
    txn_signature::varchar                          as txn_signature,
    transaction_result::varchar                     as transaction_result,
    delivered_amount::variant                       as delivered_amount,
    success::boolean                                as success,
    extra_transaction_fields::object                as extra_transaction_fields,
    date_created::timestamp_ntz(9)                  as date_created,
    date_updated::timestamp_ntz(9)                  as date_updated,
    current_timestamp::timestamp_ntz                as ingested_at,
    current_timestamp::timestamp_ntz                as updated_at
from {{ source("SONARX_XRP", "TRANSACTIONS") }}
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
-- Returns date filter on incremental, 1=1 on --full-refresh (when lookback_days is none)
