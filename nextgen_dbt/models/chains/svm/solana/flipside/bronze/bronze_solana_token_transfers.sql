{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_token_transfers",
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

{# Bronze layer: UNION of transfers, mint actions, and burn actions for stablecoin tokens.
   Classifies each transfer as 'mint', 'burn', or 'transfer' using premint address lookup.
   Incinerator address: 1nc1nerator11111111111111111111111111111111 #}

{% set incinerator = '1nc1nerator11111111111111111111111111111111' %}

with stablecoin_mints as (
    select mint_address as contract_address
    from {{ ref('svm_stablecoin_contracts_seed') }}
),

premint_addresses as (
    select premint_address
    from {{ ref('svm_premint_addresses_seed') }}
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

{# Source 1: SPL token transfers from fact_transfers (excludes native SOL) #}
spl_transfers as (
    select
        t.block_timestamp,
        t.block_timestamp::date as block_date,
        t.block_number,
        t.tx_hash,
        t.transfer_index,
        t.from_address,
        t.to_address,
        t.amount,
        t.contract_address,
        case
            when p_from.premint_address is not null then 'mint'
            when p_to.premint_address is not null then 'burn'
            else 'transfer'
        end as transfer_type,
        t.source_unique_id,
        t.source_system
    from {{ ref("raw_solana_transfers") }} t
    inner join stablecoin_mints sm
        on t.contract_address = sm.contract_address
    left join premint_addresses p_from
        on t.from_address = p_from.premint_address
    left join premint_addresses p_to
        on t.to_address = p_to.premint_address
    where t.contract_address != 'So11111111111111111111111111111111111111112'
        and {{ build_date_cte_filter(date_column='t.block_timestamp', lookback_days=lookback_days) }}
),

{# Source 2: Token mint actions (new supply creation) #}
mint_actions as (
    select
        m.block_timestamp,
        m.block_timestamp::date as block_date,
        m.block_number,
        m.tx_hash,
        m.action_index as transfer_index,
        '{{ incinerator }}' as from_address,
        m.token_account as to_address,
        m.amount,
        m.contract_address,
        'mint' as transfer_type,
        m.source_unique_id,
        m.source_system
    from {{ ref("raw_solana_token_mint_actions") }} m
    inner join stablecoin_mints sm
        on m.contract_address = sm.contract_address
    where m.succeeded = true
        and {{ build_date_cte_filter(date_column='m.block_timestamp', lookback_days=lookback_days) }}
),

{# Source 3: Token burn actions (supply destruction) #}
burn_actions as (
    select
        b.block_timestamp,
        b.block_timestamp::date as block_date,
        b.block_number,
        b.tx_hash,
        b.action_index as transfer_index,
        b.token_account as from_address,
        '{{ incinerator }}' as to_address,
        b.amount,
        b.contract_address,
        'burn' as transfer_type,
        b.source_unique_id,
        b.source_system
    from {{ ref("raw_solana_token_burn_actions") }} b
    inner join stablecoin_mints sm
        on b.contract_address = sm.contract_address
    where b.succeeded = true
        and {{ build_date_cte_filter(date_column='b.block_timestamp', lookback_days=lookback_days) }}
),

combined as (
    select * from spl_transfers
    union all
    select * from mint_actions
    union all
    select * from burn_actions
)

select
    combined.block_timestamp,
    combined.block_date,
    combined.block_number,
    combined.tx_hash,
    combined.transfer_index,
    combined.from_address,
    combined.to_address,
    combined.amount,
    combined.contract_address,
    combined.transfer_type,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    combined.source_system,
    combined.source_unique_id,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from combined
cross join chain_assignment c
