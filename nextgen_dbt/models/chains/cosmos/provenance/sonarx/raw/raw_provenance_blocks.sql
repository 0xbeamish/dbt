{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_height",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'datetime')
    ],
    merge_exclude_columns=["block_height", "ingested_at"],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_XL')],
    database="RAW",
    schema="PROVENANCE"
) }}

{# RAW layer: Extract all columns AS-IS from SonarX Provenance BLOCKS view
   - Type casting only, no transforms, no renames
   - Provenance is a Cosmos SDK chain (Tendermint BFT consensus)
   - PROPOSER_ADDRESS is hex format (validator address)
   - CHAIN_ID is "pio-mainnet-1"
#}

with source_data as (
    select
        block_height::number(38,0) as block_height,
        timestamp::number(38,0) as timestamp,
        datetime::timestamp_ntz as datetime,
        block_hash::varchar as block_hash,
        block_parts_hash::varchar as block_parts_hash,
        block_parts_total::number(38,0) as block_parts_total,
        block_version::number(38,0) as block_version,
        chain_id::varchar as chain_id,
        last_block_hash::varchar as last_block_hash,
        last_block_parts_hash::varchar as last_block_parts_hash,
        last_block_parts_total::number(38,0) as last_block_parts_total,
        last_commit_hash::varchar as last_commit_hash,
        data_hash::varchar as data_hash,
        validators_hash::varchar as validators_hash,
        next_validators_hash::varchar as next_validators_hash,
        consensus_hash::varchar as consensus_hash,
        app_hash::varchar as app_hash,
        last_results_hash::varchar as last_results_hash,
        evidence_hash::varchar as evidence_hash,
        proposer_address::varchar as proposer_address,
        evidence::variant as evidence,
        encoded_transactions::variant as encoded_transactions,
        total_gas_used::number(38,0) as total_gas_used,
        total_gas_wanted::number(38,0) as total_gas_wanted,
        transaction_count::number(38,0) as transaction_count,
        is_reorg::boolean as is_reorg,
        date_created::timestamp_ntz as date_created,
        date_updated::timestamp_ntz as date_updated,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("SONARX_PROVENANCE", "BLOCKS") }}
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
