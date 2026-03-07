{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'datetime')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_TRON_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TRON_MEDIUM', 'NEXTGEN_TRON_XL')],
    database="RAW",
    schema="TRON"
) }}

{# RAW layer: Extract all columns AS-IS from SonarX BLOCKS view
   - Type casting only, no transforms, no NULL-padding, no renames
   - SonarX provides DATETIME as timestamp_ntz(3) and TIMESTAMP as Unix epoch ms
   - WITNESS_ADDRESS is Tron T-prefix format (only format available for blocks)
   - DATE_CREATED/DATE_UPDATED are SonarX audit columns
#}

with source_data as (
    select
        block_number::number(38,0) as block_number,
        timestamp::number(38,0) as timestamp,
        datetime::timestamp_ntz as datetime,
        block_hash::varchar(16777216) as block_hash,
        version::number(38,0) as version,
        parent_hash::varchar(16777216) as parent_hash,
        tx_trie_root::varchar(16777216) as tx_trie_root,
        witness_address::varchar(16777216) as witness_address,
        witness_signature::varchar(16777216) as witness_signature,
        trx_burned::float as trx_burned,
        bandwidth_consumption::float as bandwidth_consumption,
        energy_consumption::number(38,0) as energy_consumption,
        transactions_count::number(38,0) as transactions_count,
        is_reorg::boolean as is_reorg,
        date_created::timestamp_ntz as date_created,
        date_updated::timestamp_ntz as date_updated,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("SONARX_TRON", "BLOCKS") }}
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='datetime',
    lookback_days=lookback_days
) }}
