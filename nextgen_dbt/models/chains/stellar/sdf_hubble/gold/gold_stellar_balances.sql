{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key=['block_date', 'address', 'contract_address'],
    cluster_by=['block_date', 'address'],
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    tags=['stellar', 'nextgen-stellar', 'stellar_facts'],
    group='stellar',
    pre_hook=[
        "{{ refresh_iceberg_table('gold_stellar_balances_iceberg') }}",
        "{{ create_iceberg_table('gold_stellar_balances_iceberg') }}",
        "{{ refresh_iceberg_table_execute('gold_stellar_balances_iceberg') }}"
    ]
) }}

{#
    Nextgen Stellar end-of-day balances per (block_date, address,
    contract_address). 4-component SDF balance split summed to canonical
    `balance`; component breakdown preserved in additional_chain_metadata.
    Decimal-adjusted at source (SDF asset_balances__daily_agg). Lands at
    GOLD.STELLAR.gold_stellar_balances.

    Bronze dropped previous_balance + daily_net_flow_native (LAG ratchet
    bug under partition re-materialization). Slice 5 rebuilds them at
    vw_stellar_balances_enriched (view layer over this fact).
#}

select
    block_date,
    address,
    contract_address,
    symbol,
    asset_code,
    asset_issuer,
    asset_type,
    contract_id,
    balance,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ source('LEGACY_PROD', 'gold_stellar_balances_iceberg') }}
{% if is_incremental() %}
{# Reviewer flag PR #4591 finding #2: embedded `(select max(...) from {{ this }})` is opaque to Snowflake's pruner. Use parse-time
   literal substitution via get_max_block_timestamp(this, 'block_date') so the WHERE clause emits a concrete value the pruner can use. #}
{%- set _max_ts = get_max_block_timestamp(this, 'block_date') -%}
{% if _max_ts is not none %}
where block_date >= dateadd('day', -3, '{{ _max_ts }}'::date)
{% endif %}
{% endif %}
