{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="block_timestamp::date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TON_LARGE', 'NEXTGEN_TON_2XL')],
    full_refresh=var("allow_full_refresh_ton_raw", false),
    database="RAW",
    schema="TON",
    group="ton"
) }}

{# RAW layer: 1:1 incremental table over ton-index RAW_TON_TRANSACTIONS_AVRO
   source with type casting only. Materialized incremental (PR #4761) — was a
   view; refactor matches Ethereum raw pattern so bronze-vs-raw parity tests
   can succeed (view-based raw had no native partition pruning).

   SOURCE SHAPE: single VARIANT column AVRO_RAW with ~70 nested keys. This
   view surfaces the subset needed by Bronze transactions + derived blocks
   + derived native_transfers. Additional fields remain accessible through
   the source VARIANT for future models without changing this layer.

   FIELD MAPPING (naming follows TON canonical terms, not SVM mapping):
     hash                         → tx_hash                (base64, 44 chars, '=' padded)
     lt                           → lt                     (logical time, BIGINT, monotonic per account)
     now                          → block_timestamp        (unix seconds → TIMESTAMP_NTZ)
     account                      → account                (workchain:hex-upper — case-preserve)
     block_workchain              → workchain              (-1 masterchain, 0 basechain)
     block_shard                  → shard                  (BIGINT, can be negative, TON shard bitmask)
     block_seqno                  → seqno                  (BIGINT, workchain+shard block id)
     mc_block_seqno               → mc_block_seqno         (BIGINT, masterchain reference)
     descr                        → descr                  (tx kind: 'ord', 'tick_tock', …)
     orig_status / end_status     → orig_status / end_status
     aborted                      → aborted                (BOOLEAN)
     compute_success              → compute_success
     action_success               → action_success
     total_fees                   → total_fees_nano        (nanoTON — divide by 1e9 at Bronze)
     storage_fees_collected       → storage_fees_nano
     compute_gas_fees             → compute_gas_fees_nano
     action_total_action_fees     → action_fees_nano
     action_total_fwd_fees        → fwd_fees_nano
     account_state_code_hash_after → account_code_hash     (for ton_tagged_interfaces join)
     prev_trans_hash / prev_trans_lt → prev_trans_hash / prev_trans_lt
     trace_id                     → trace_id

   Earliest tx timestamps in source pre-date 2022 (backfill artifacts); legacy
   filters from 2022-06-28 as the data-available floor. We replicate the same
   floor here to keep parity simple and avoid surfacing known-bad early rows.

   No address normalization, no decimal adjust, no dedup — all pushed to Bronze. #}

select
    avro_raw:hash::varchar                         as tx_hash,
    avro_raw:lt::number(38,0)                      as lt,
    avro_raw:now::timestamp_ntz                    as block_timestamp,
    avro_raw:account::varchar                      as account,
    avro_raw:block_workchain::number(38,0)         as workchain,
    avro_raw:block_shard::number(38,0)             as shard,
    avro_raw:block_seqno::number(38,0)             as seqno,
    avro_raw:mc_block_seqno::number(38,0)          as mc_block_seqno,
    avro_raw:descr::varchar                        as descr,
    avro_raw:orig_status::varchar                  as orig_status,
    avro_raw:end_status::varchar                   as end_status,
    avro_raw:aborted::boolean                      as aborted,
    avro_raw:compute_success::boolean              as compute_success,
    avro_raw:action_success::boolean               as action_success,
    avro_raw:total_fees::number(38,0)              as total_fees_nano,
    avro_raw:storage_fees_collected::number(38,0)  as storage_fees_nano,
    avro_raw:compute_gas_fees::number(38,0)        as compute_gas_fees_nano,
    avro_raw:action_total_action_fees::number(38,0) as action_fees_nano,
    avro_raw:action_total_fwd_fees::number(38,0)   as fwd_fees_nano,
    avro_raw:account_state_code_hash_after::varchar as account_code_hash,
    avro_raw:prev_trans_hash::varchar              as prev_trans_hash,
    avro_raw:prev_trans_lt::number(38,0)           as prev_trans_lt,
    avro_raw:trace_id::varchar                     as trace_id,
    current_timestamp::timestamp_ntz               as ingested_at,
    current_timestamp::timestamp_ntz               as updated_at
from {{ source("TON_INDEX_LANDING", "raw_ton_transactions_avro") }}
where avro_raw:now::timestamp_ntz >= '2022-06-28'
  and {{ build_date_cte_filter(
          date_column='avro_raw:now::timestamp_ntz',
          lookback_days=lookback_days
      ) }}
