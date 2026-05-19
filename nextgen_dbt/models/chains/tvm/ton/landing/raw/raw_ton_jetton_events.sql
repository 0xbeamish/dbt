{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_jetton_events",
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

{# RAW layer: 1:1 incremental table over ton-index RAW_TON_JETTON_EVENTS_AVRO
   source with type casting only. Materialized incremental (PR #4761) — was a
   view; refactor matches Ethereum raw pattern. This is the SVM
   `raw_solana_transfers` equivalent — the pre-decoded jetton
   transfer/mint/burn event feed.

   FIELD MAPPING (17 nested keys surfaced 1:1, plus ingest timestamps):
     type                  → event_type    ('transfer' | 'mint' | 'burn')
     tx_hash               → tx_hash       (base64)
     tx_lt                 → tx_lt         (BIGINT)
     utime                 → block_timestamp
     jetton_master         → jetton_master (contract address — canonical jetton id)
     jetton_wallet         → jetton_wallet (per-holder wallet contract, sender-side)
     source                → source        (EOA owner — already resolved by ton-index)
     destination           → destination   (EOA owner)
     response_destination  → response_destination (can be 'addr_none' marker)
     amount                → amount_raw    (RAW integer — divide by pow(10, decimals) at Bronze)
     forward_ton_amount    → forward_ton_amount_nano (nanoTON — divide by 1e9 at Bronze if surfaced)
     query_id              → query_id
     comment               → comment
     forward_payload       → forward_payload
     custom_payload        → custom_payload
     tx_aborted            → tx_aborted    (BOOLEAN — Bronze filters succeeded=NOT tx_aborted)
     trace_id              → trace_id

   NO dedup, NO decimal adjust, NO filters here — all pushed to Bronze per
   approved decisions:
     - decimal-adjust amount_raw / pow(10, decimals) using NUMBER(38,9)
       (not ::float) at Bronze;
     - composite PK (tx_hash, tx_lt, jetton_wallet, destination) — NOT the
       legacy QUALIFY ROW_NUMBER(); multi-leg routing events are preserved.

   Addresses stay case-preserve (uppercase hex). No lowercasing. #}

select
    avro_raw:type::varchar                       as event_type,
    avro_raw:tx_hash::varchar                    as tx_hash,
    avro_raw:tx_lt::number(38,0)                 as tx_lt,
    avro_raw:utime::timestamp_ntz                as block_timestamp,
    avro_raw:jetton_master::varchar              as jetton_master,
    avro_raw:jetton_wallet::varchar              as jetton_wallet,
    avro_raw:source::varchar                     as source,
    avro_raw:destination::varchar                as destination,
    avro_raw:response_destination::varchar       as response_destination,
    avro_raw:amount::number(38,0)                as amount_raw,
    avro_raw:forward_ton_amount::number(38,0)    as forward_ton_amount_nano,
    avro_raw:query_id::varchar                   as query_id,
    avro_raw:comment::varchar                    as comment,
    avro_raw:forward_payload::varchar            as forward_payload,
    avro_raw:custom_payload::varchar             as custom_payload,
    avro_raw:tx_aborted::boolean                 as tx_aborted,
    avro_raw:trace_id::varchar                   as trace_id,
    current_timestamp::timestamp_ntz             as ingested_at,
    current_timestamp::timestamp_ntz             as updated_at
from {{ source("TON_INDEX_LANDING", "raw_ton_jetton_events_avro") }}
where avro_raw:utime::timestamp_ntz >= '2022-06-28'
  and {{ build_date_cte_filter(
          date_column='avro_raw:utime::timestamp_ntz',
          lookback_days=lookback_days
      ) }}
