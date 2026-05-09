{{ config(
    alias="fact_transactions",
    materialized="view",
    database="RAW",
    schema="RIPPLE",
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="ripple"
) }}

{# RAW layer: 1:1 view over Sonarverse XRP share source with type casting only.
   No renaming, no filtering — exact mirror of source schema. Bronze applies
   symbol hex-ASCII decode, DELIVERED_AMOUNT typed split, and drops→XRP
   normalization.

   Source cardinality as of 2026-04-24: ~4.38B rows, 2013-01-02 onward.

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
