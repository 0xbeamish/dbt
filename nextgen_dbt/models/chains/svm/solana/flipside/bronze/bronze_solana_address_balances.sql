{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_address_balances",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_SOLANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SOLANA_SMALL', 'NEXTGEN_SOLANA_XL')],
    post_hook=["{{ set_clustering_key(['contract_address', 'block_date']) }}"],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="SOLANA",
    group="solana"
) }}

{# Bronze layer: Daily stablecoin token balances.
   Filtered to stablecoin mints with balance_changed_on_date = true. #}

with stablecoin_mints as (
    select mint_address as contract_address
    from {{ ref('svm_stablecoin_contracts_seed') }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'solana'
        and is_current = true
),

raw_balances as (
    select r.*
    from {{ ref("raw_solana_token_daily_balances") }} r
    inner join stablecoin_mints sm
        on r.contract_address = sm.contract_address
    where r.balance_changed_on_date = true
        and {{ build_date_cte_filter(date_column='r.block_date', lookback_days=lookback_days) }}
)

select
    r.block_date,
    r.address,
    r.contract_address,
    r.balance_raw,
    r.owner_address,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    r.source_system,
    r.source_unique_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from raw_balances r
cross join chain_assignment c
