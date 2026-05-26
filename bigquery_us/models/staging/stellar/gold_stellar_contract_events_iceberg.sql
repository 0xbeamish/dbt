{# Iceberg replication. event_id is unique at Bronze (SHA256(tx_id||op_id||xdr)). Idempotency here is partition-replacement via insert_overwrite — no unique_key needed. See PR #5020. #}

{{
    config(
        materialized='incremental',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        cluster_by='block_timestamp',
        partition_by={'field': 'block_date', 'data_type': 'date'},
        tags=['stellar', 'nextgen-stellar', 'iceberg-replication'],
        group='stellar',
        incremental_strategy='insert_overwrite',
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_block_date = get_max_timestamp(this, 'block_date', partition_filter_lookback_days=90) %}

select *
from {{ ref('gold_stellar_contract_events') }}
where block_date >=
{% if is_incremental() and max_block_date and lookback_days is not none %}
  date_sub(date('{{ max_block_date }}'), interval {{ lookback_days }} day)
{% else %}
  date_sub(current_date(), interval {{ bootstrap_days }} day)
{% endif %}
