{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_native_transfers",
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

{# RAW layer: DERIVED native transfers incremental table (scope: gas-fee flows).
   Materialized incremental (PR #4761) — was a view; refactor matches Ethereum
   raw pattern.

   The ton-index source set exposed to this project has NO message-level
   feed (no `raw_ton_messages_avro`), which is where true peer-to-peer
   native-TON transfers live on TON. For this rollout we scope native
   transfers to the gas-fee flow: one row per transaction representing
   the nanoTON consumed by the network for that tx (storage + compute +
   action + forward fees). This parallels EVM's `native_transfer_source='gas_fee'`
   rows in fact_evm_native_transfers.

   A future expansion can add raw_ton_message_transfers sourced from a
   messages AVRO feed when that becomes available; the family's
   `native_transfers` fact_type will UNION both.

   FIELD MAPPING (derived):
     hash                → transaction_hash
     now                 → block_timestamp
     account             → from_address   (account that paid the fee)
     NULL                → to_address     (validators / system — no discrete recipient at tx level)
     total_fees          → amount_nano    (RAW nanoTON; Bronze divides by 1e9)
     lt                  → event_index    (logical time — strictly monotonic per account, suitable as event ordering)

   This is intentionally a view so the derivation is transparent and
   cheap per incremental window at Bronze. #}

select
    avro_raw:hash::varchar               as transaction_hash,
    avro_raw:now::timestamp_ntz          as block_timestamp,
    avro_raw:account::varchar            as from_address,
    null::varchar                        as to_address,
    avro_raw:total_fees::number(38,0)    as amount_nano,
    avro_raw:lt::number(38,0)            as event_index,
    avro_raw:trace_id::varchar           as trace_id,
    current_timestamp::timestamp_ntz     as ingested_at,
    current_timestamp::timestamp_ntz     as updated_at
from {{ source("TON_INDEX_LANDING", "raw_ton_transactions_avro") }}
where avro_raw:now::timestamp_ntz >= '2022-06-28'
  and avro_raw:total_fees is not null
  and avro_raw:total_fees::number(38,0) > 0
  and {{ build_date_cte_filter(
          date_column='avro_raw:now::timestamp_ntz',
          lookback_days=lookback_days
      ) }}
