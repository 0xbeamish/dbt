{#
    Iceberg replication of gold_stellar_balances. Daily snapshot grain —
    filter on block_date instead of block_timestamp.
#}

{{
    config(
        materialized='incremental',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        cluster_by='block_date',
        partition_by={'field': 'block_date', 'data_type': 'date'},
        tags=['stellar', 'nextgen-stellar', 'iceberg-replication'],
        group='stellar',
        incremental_strategy='merge',
        unique_key=['block_date', 'address', 'contract_address'],
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_block_date = get_max_timestamp(this, 'block_date', partition_filter_lookback_days=90) %}

select *
from {{ ref('gold_stellar_balances') }}
where block_date >=
{% if is_incremental() and max_block_date and lookback_days is not none %}
  date_sub(date('{{ max_block_date }}'), interval {{ lookback_days }} day)
{% else %}
  date_sub(current_date(), interval {{ bootstrap_days }} day)
{% endif %}
