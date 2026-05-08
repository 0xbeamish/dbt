{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_native_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TON_LARGE', 'NEXTGEN_TON_XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_ton_native_transfers", false),
    database="BRONZE",
    schema="TON",
    group="ton"
) }}

{# Bronze layer: TON native-transfer flows, scoped to gas-fee consumption.

   CURRENT SCOPE (gas-fee rows only):
     Each transaction contributes one row representing nanoTON consumed by
     the network for that tx (storage + compute + action + forward fees).
     Parallels EVM's native_transfer_source='gas_fee' rows. The from_address
     is the account that paid the fee; to_address is NULL (no discrete
     recipient at tx level — fees flow to validators/system).

   WHY NOT PEER-TO-PEER NATIVE TRANSFERS:
     True p2p native-TON flows live in the message layer (internal/external
     messages on a tx). The ton-index source set exposed to this project has
     NO message-level AVRO feed, so we cannot surface them without adding
     upstream ingestion (out of scope). This gap is documented; when a
     messages AVRO becomes available, add raw_ton_message_transfers and
     UNION at this bronze layer or the family level. Until then,
     fact_tvm_native_transfers = gas-fee flows only.

   AMOUNT DECIMAL ADJUST (HARD RULE):
     amount_nano / pow(10, 9) with NUMBER(38,18) output. NOT ::float.
     Legacy casts fees to FLOAT; we keep full precision to avoid
     sub-1000-nanoTON rounding (matches the solana_legacy_tx_fee_precision
     feedback entry — do the same here for consistency across VM families).

   ADDRESS CASE: from_address is `account` (workchain:hex-upper) — case-preserve.

   event_index: logical time (lt). Monotonic per account, unique within a
   tx's sequence — suitable as the stable ordering column for composite
   unique keys downstream. #}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'ton'
        and is_current = true
),

raw_nt as (
    select * from {{ ref("raw_ton_native_transfers") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_timestamp::date                         as block_date,
    null::number(38,0)                              as block_number,
    r.transaction_hash,
    r.event_index,
    r.from_address,
    r.to_address,
    (r.amount_nano / pow(10, 9))::number(38, 18)    as amount,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'ton_index'                                     as source_system,
    concat_ws('|',
        r.transaction_hash,
        r.event_index::varchar
    )                                               as source_unique_id,
    object_construct(
        'native_transfer_source', 'gas_fee',
        'amount_nano',            r.amount_nano,
        'trace_id',               r.trace_id
    )::variant                                      as additional_chain_metadata,
    md5(concat_ws('|',
        coalesce(r.from_address, ''),
        coalesce(r.to_address, ''),
        coalesce(r.amount_nano::varchar, '')
    ))                                              as source_row_hash,
    current_timestamp::timestamp_ntz                as ingested_at,
    current_timestamp::timestamp_ntz                as updated_at
from raw_nt r
cross join chain_assignment c
