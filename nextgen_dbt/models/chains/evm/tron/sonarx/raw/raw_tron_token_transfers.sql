{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_token_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "log_index", "internal_transaction_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'datetime')
    ],
    merge_exclude_columns=["transaction_hash", "log_index", "internal_transaction_index", "ingested_at"],
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_XL')],
    database="RAW",
    schema="TRON"
) }}

{# RAW layer: Extract all 24 columns AS-IS from SonarX TOKEN_TRANSFERS view
   - Type casting only, no transforms, no NULL-padding, no renames
   - SonarX provides both EVM (0x) and TRX (T-prefix) format addresses
   - TYPE field indicates transfer type: TRC20, TRC10, TRC721, Internal
   - This is pre-decoded transfer data (analogous to Tempo's TIP-20 transfers)
   - DATE_CREATED/DATE_UPDATED are SonarX audit columns
#}

with source_data as (
    select
        block_number::number(38,0) as block_number,
        timestamp::number(38,0) as timestamp,
        datetime::timestamp_ntz as datetime,
        block_hash::varchar(16777216) as block_hash,
        transaction_index::number(38,0) as transaction_index,
        transaction_hash::varchar(16777216) as transaction_hash,
        log_index::number(38,0) as log_index,
        internal_transaction_index::number(38,0) as internal_transaction_index,
        from_address::varchar(16777216) as from_address,
        to_address::varchar(16777216) as to_address,
        trx_from_address::varchar(16777216) as trx_from_address,
        trx_to_address::varchar(16777216) as trx_to_address,
        evm_contract_address::varchar(16777216) as evm_contract_address,
        trx_contract_address::varchar(16777216) as trx_contract_address,
        evm_token_address::varchar(16777216) as evm_token_address,
        token_address::varchar(16777216) as token_address,
        symbol::varchar(16777216) as symbol,
        name::varchar(16777216) as name,
        try_to_number(source_value::varchar, 38, 0) as source_value,
        value::float as value,
        type::varchar(8) as type,
        transaction_info_result::varchar(16777216) as transaction_info_result,
        date_created::timestamp_ntz as date_created,
        date_updated::timestamp_ntz as date_updated,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("SONARX_TRON", "TOKEN_TRANSFERS") }}
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
