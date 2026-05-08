{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="view",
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

   Materialized as view — the DISTINCT scan is deferred to whoever reads
   the RAW model; Bronze's incremental window keeps each run cheap. If
   this ever becomes hot-path we can promote to incremental there.

   PERF: the GROUP BY here is an outer aggregation, so a downstream
   WHERE on block_timestamp cannot be pushed through it — Bronze's
   lookback alone forced a full ~3.3B-row scan of the transactions AVRO
   per incremental run. We bound the *inner* scan with the standard
   build_date_cte_filter on tx_timestamp (avro_raw:now). Logical floor
   `>= '2022-06-28'` is preserved as a hard data-availability boundary;
   on --full-refresh, build_date_cte_filter returns 1=1 so all-history
   is restored.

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
