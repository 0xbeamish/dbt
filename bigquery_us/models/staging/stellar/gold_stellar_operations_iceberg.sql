{#
    Iceberg replication of gold_stellar_operations.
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
        unique_key='operation_id',
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_block_date = get_max_timestamp(this, 'block_date', partition_filter_lookback_days=90) %}

{# gold_stellar_operations exposes details_json as native BQ JSON, which the
   Iceberg table format doesn't support. Stringify here so the replicated copy
   is Iceberg-compatible. Bronze + gold layers keep the JSON shape. #}
select
    * except (details_json),
    to_json_string(details_json) as details_json
from {{ ref('gold_stellar_operations') }}
where block_date >=
{% if is_incremental() and max_block_date and lookback_days is not none %}
  date_sub(date('{{ max_block_date }}'), interval {{ lookback_days }} day)
{% else %}
  date_sub(current_date(), interval {{ bootstrap_days }} day)
{% endif %}
