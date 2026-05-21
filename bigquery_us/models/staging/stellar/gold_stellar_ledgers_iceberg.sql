{#
    Iceberg replication of gold_stellar_ledgers — exposes the BQ-side Gold
    view through BigLake Metastore so Snowflake can read the same Parquet
    via external volume + iceberg stage. Pattern mirrors
    fact_stellar_token_transfers_bigquery_iceberg.sql.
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
        unique_key='block_number',
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_block_date = get_max_timestamp(this, 'block_date', partition_filter_lookback_days=90) %}

select *
from {{ ref('gold_stellar_ledgers') }}
where block_date >=
{% if is_incremental() and max_block_date and lookback_days is not none %}
  date_sub(date('{{ max_block_date }}'), interval {{ lookback_days }} day)
{% else %}
  date_sub(current_date(), interval {{ bootstrap_days }} day)
{% endif %}
