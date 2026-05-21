{#
    Iceberg replication of gold_stellar_token_transfers. Distinct from the
    pre-existing fact_stellar_token_transfers_bigquery_iceberg, which reads
    from the legacy hubble token_transfers source directly; this one reads
    from the nextgen Gold view (classic + Soroban unified) and will replace
    the legacy producer once slice 5 finishes wiring metrics off the nextgen
    Stellar gold.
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
        unique_key='unique_key',
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_block_date = get_max_timestamp(this, 'block_date', partition_filter_lookback_days=90) %}

select *
from {{ ref('gold_stellar_token_transfers') }}
where block_date >=
{% if is_incremental() and max_block_date and lookback_days is not none %}
  date_sub(date('{{ max_block_date }}'), interval {{ lookback_days }} day)
{% else %}
  date_sub(current_date(), interval {{ bootstrap_days }} day)
{% endif %}
