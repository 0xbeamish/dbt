{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_native_transfers",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_SOLANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SOLANA_SMALL', 'NEXTGEN_SOLANA_XL')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="SOLANA",
    group="solana"
) }}

{# Bronze layer: Native SOL transfers from fact_transfers.
   Filters to native SOL mint, excludes self-transfers and incinerator address. #}

{% set sol_mint = 'So11111111111111111111111111111111111111112' %}
{% set incinerator = '1nc1nerator11111111111111111111111111111111' %}

with chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'solana'
        and is_current = true
),

raw_native as (
    select * from {{ ref("raw_solana_transfers") }}
    where contract_address = '{{ sol_mint }}'
        and from_address != to_address
        and from_address != '{{ incinerator }}'
        and to_address != '{{ incinerator }}'
        and {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
)

select
    r.block_timestamp,
    r.block_timestamp::date as block_date,
    r.block_number,
    r.tx_hash,
    r.transfer_index,
    r.from_address,
    r.to_address,
    r.amount,
    r.contract_address,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    r.source_system,
    r.source_unique_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_native r
cross join chain_assignment c
