{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_timestamp')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    snowflake_warehouse='NEXTGEN_APTOS_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_APTOS_MEDIUM', 'NEXTGEN_APTOS_2XL')],
    database="RAW",
    schema="APTOS"
) }}

{# RAW layer: Extract all columns AS-IS from APTOS_FLIPSIDE.CORE.FACT_BLOCKS
   - Type casting only, no transforms, no renames
   - Aptos pseudo-blocks: BLOCK_NUMBER ≠ Aptos versions (global tx sequence); FIRST_VERSION/LAST_VERSION carry the version range
   - Filter BLOCK_TIMESTAMP >= '2022-10-01' to drop epoch-0 sentinels (mainnet genesis 2022-10-12)
#}

with source_data as (
    select
        block_number::number(38,0) as block_number,
        block_timestamp::timestamp_ntz as block_timestamp,
        block_hash::varchar as block_hash,
        first_version::number(38,0) as first_version,
        last_version::number(38,0) as last_version,
        tx_count::number(38,0) as tx_count,
        fact_blocks_id::varchar as fact_blocks_id,
        inserted_timestamp::timestamp_ntz as inserted_timestamp,
        modified_timestamp::timestamp_ntz as modified_timestamp,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("APTOS_FLIPSIDE", "FACT_BLOCKS") }}
    where block_timestamp >= '2022-10-01'
)

select *
from source_data
where {{ build_date_cte_filter(
    date_column='block_timestamp',
    lookback_days=lookback_days
) }}
