{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized='incremental',
    incremental_strategy='delete+insert',
    unique_key='unique_key',
    cluster_by=['block_date'],
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    database='GOLD',
    schema='STELLAR',
    snowflake_warehouse='NEXTGEN_STELLAR_LARGE',
    tags=['stellar', 'nextgen-stellar', 'stellar_facts'],
    group='stellar',
    pre_hook=[
        "{{ refresh_iceberg_table('gold_stellar_token_transfers_iceberg') }}",
        "{{ create_iceberg_table('gold_stellar_token_transfers_iceberg') }}",
        "{{ refresh_iceberg_table_execute('gold_stellar_token_transfers_iceberg') }}"
    ]
) }}

{#
    Nextgen Stellar token transfers — unified classic + Soroban
    (is_soroban discriminator on the row). contract_address synthesized at
    BQ Bronze ('native' for XLM, asset_code-asset_issuer for classic credit
    assets, contract_id for Soroban SAC). Lands at GOLD.STELLAR.gold_stellar_token_transfers.

    Stellar StrKey addresses are Base32 case-sensitive — bronze_protocol_contracts
    case-preserves stellar; all downstream joins use direct equality (no lower()).
#}

select
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    transaction_id,
    transfer_index,
    transfer_type,
    from_address,
    to_address,
    to_muxed,
    from_address_type,
    to_address_type,
    contract_address,
    symbol,
    asset_code,
    asset_issuer,
    asset_type,
    contract_id,
    amount,
    source_value,
    event_topic,
    event_type,
    is_soroban,
    unique_key,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    source_unique_id,
    source_row_hash,
    ingested_at,
    updated_at
from {{ source('LEGACY_PROD', 'gold_stellar_token_transfers_iceberg') }}
{% if is_incremental() %}
{# Reviewer flag PR #4591 finding #2: embedded `(select max(...) from {{ this }})` is opaque to Snowflake's pruner. Use parse-time
   literal substitution via get_max_block_timestamp(this, 'block_timestamp') so the WHERE clause emits a concrete value the pruner can use. #}
{%- set _max_ts = get_max_block_timestamp(this, 'block_timestamp') -%}
{% if _max_ts is not none %}
where block_timestamp >= dateadd('day', -3, '{{ _max_ts }}'::timestamp_ntz)
{% endif %}
{% endif %}
