{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'datetime')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    snowflake_warehouse='NEXTGEN_PROVENANCE_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_PROVENANCE_MEDIUM', 'NEXTGEN_PROVENANCE_XL')],
    database="RAW",
    schema="PROVENANCE"
) }}

{# RAW layer: Extract all columns AS-IS from SonarX Provenance TRANSACTIONS view
   - Type casting only, no transforms
   - FEE is human-readable (HASH), SOURCE_FEE is atomic (nhash, 9 decimals)
   - FEE_TOKEN_ADDRESS is "nhash" for all native fee payments
   - ENCODED_TRANSACTION contains protobuf-encoded tx data
#}

with source_data as (
    select
        block_height::number(38,0) as block_height,
        timestamp::number(38,0) as timestamp,
        datetime::timestamp_ntz as datetime,
        block_hash::varchar as block_hash,
        transaction_hash::varchar as transaction_hash,
        transaction_index::number(38,0) as transaction_index,
        gas_used::number(38,0) as gas_used,
        gas_wanted::number(38,0) as gas_wanted,
        source_fee::number(38,0) as source_fee,
        fee::float as fee,
        usd_fee::float as usd_fee,
        fee_token_address::varchar as fee_token_address,
        fee_token_name::varchar as fee_token_name,
        fee_token_symbol::varchar as fee_token_symbol,
        success::boolean as success,
        error_message::varchar as error_message,
        info::varchar as info,
        codespace::varchar as codespace,
        data::varchar as data,
        code::number(38,0) as code,
        proof_data::varchar as proof_data,
        proof_root_hash::varchar as proof_root_hash,
        proof_total_transactions::number(38,0) as proof_total_transactions,
        proof_index::number(38,0) as proof_index,
        proof_leaf_hash::varchar as proof_leaf_hash,
        proof_aunts::variant as proof_aunts,
        encoded_transaction::varchar as encoded_transaction,
        is_from_block_results::boolean as is_from_block_results,
        date_created::timestamp_ntz as date_created,
        date_updated::timestamp_ntz as date_updated,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("SONARX_PROVENANCE", "TRANSACTIONS") }}
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
