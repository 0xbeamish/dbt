{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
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

{# RAW layer: DERIVED blocks view.

   TON has NO dedicated blocks AVRO feed — ton-index exposes transactions
   keyed by (workchain, shard, seqno) with mc_block_seqno as the
   masterchain reference. This view reconstructs a minimal blocks
   representation by DISTINCT-ing the block identity tuple out of the
   transactions AVRO and aggregating tx_count/block_timestamp (MIN of
   `now`) per block. Bronze layer further enriches and materializes.

   Materialized as **incremental delete+insert** (PR #4761) to match the
   Ethereum raw pattern (`raw_ethereum_blocks` + others). Previously a view —
   that worked but the GROUP BY blocked predicate pushdown, so every
   downstream read scanned the full ~3.3B-row transactions AVRO. The
   incremental table caches the DISTINCT result by date partition and
   downstream models do cheap scans against a properly-clustered table.

   Concretely:
   - `unique_key="block_timestamp::date"` — date-partitioned delete+insert
   - `incremental_predicates=[build_date_pred_filter(...)]` — bound DELETE scope
   - `build_date_cte_filter` on the source CTE — bound INSERT scan
   - Logical floor `>= '2022-06-28'` preserved as hard data-availability bound
   - On --full-refresh (`allow_full_refresh_ton_raw=true`), build_date_cte_filter
     returns 1=1 so all-history is rebuilt. First deploy required full-refresh.

   KEY SHAPE: (workchain, shard, seqno) uniquely identifies a TON block.
   mc_block_seqno is the masterchain block that references this shard
   block. Multiple workchain:shard combinations can point at the same
   mc_block_seqno (basechain shards + masterchain itself).

   NOTE: MIN(now) is the earliest tx timestamp inside the block — TON
   doesn't expose a block-header timestamp through transactions AVRO.
   This is a close approximation (sub-second), and the only available
   signal at this layer. #}

with distinct_blocks as (
    select
        avro_raw:block_workchain::number(38,0)    as workchain,
        avro_raw:block_shard::number(38,0)        as shard,
        avro_raw:block_seqno::number(38,0)        as seqno,
        avro_raw:mc_block_seqno::number(38,0)     as mc_block_seqno,
        avro_raw:now::timestamp_ntz               as tx_timestamp
    from {{ source("TON_INDEX_LANDING", "raw_ton_transactions_avro") }}
    where avro_raw:now::timestamp_ntz >= '2022-06-28'
      and {{ build_date_cte_filter(
              date_column='avro_raw:now::timestamp_ntz',
              lookback_days=lookback_days
          ) }}
)

select
    workchain,
    shard,
    seqno,
    mc_block_seqno,
    min(tx_timestamp) as block_timestamp,
    count(*)          as tx_count,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from distinct_blocks
group by workchain, shard, seqno, mc_block_seqno
