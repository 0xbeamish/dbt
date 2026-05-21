{#
    Iceberg replication of gold_stellar_contract_events. Uses event_id
    (TO_HEX(SHA256(contract_event_xdr)) — set at Bronze) as unique_key per
    the slice 3 review finding that (tx, op, contract) was only 7.6% distinct
    on a 63M-row sample. NULL xdr → NULL event_id is filtered at Bronze
    (bronze_stellar_contract_events) so MERGE here doesn't trip on it.
#}

{{
    config(
        materialized='incremental',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        cluster_by='block_timestamp',
        partition_by={'field': 'block_date', 'data_type': 'date'},
        tags=['stellar', 'nextgen-stellar', 'iceberg-replication'],
        group='stellar',
        incremental_strategy='merge',
        unique_key='event_id',
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_block_date = get_max_timestamp(this, 'block_date', partition_filter_lookback_days=90) %}

{# Dedup by event_id at the iceberg-producer layer. NULL xdr → NULL event_id
   is filtered upstream at bronze; rare collisions here are re-ingested events
   (same xdr processed twice during a backfill window). MERGE's incremental
   strategy rejects multi-source-to-one-target so we collapse here. #}
select *
from {{ ref('gold_stellar_contract_events') }}
where block_date >=
{% if is_incremental() and max_block_date and lookback_days is not none %}
  date_sub(date('{{ max_block_date }}'), interval {{ lookback_days }} day)
{% else %}
  date_sub(current_date(), interval {{ bootstrap_days }} day)
{% endif %}
qualify row_number() over (partition by event_id order by block_timestamp desc) = 1
