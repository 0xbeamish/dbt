-- depends_on: {{ ref('gold_protocol_contracts') }}
{% set lookback_days = get_lookback_days() %}

{# `bridge_has_rows` gates the source-CTE OR-clause for partition pruning per PR #4308.
   When true, the OR-clause is emitted (CTE widens to all-time history of detected
   contracts). When false, the OR-clause is dropped (steady-state — Snowflake prunes
   to the lookback-window partitions only, ~100x scan reduction vs the un-gated shape).

   Probe + fail-safe live in `is_bridge_populated` (closes #4358 extraction).
   Default-invert (closes #4363): the macro returns true on probe failure to
   preserve the OR-clause and avoid silent data loss when DELETE-side
   incremental_predicates still reach the bridge. #}
{% set bridge_has_rows = false %}
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='solana_stablecoin_token_transfers',
      bridge_table_name='_sc_tt_detected_contracts',
      log_header='SOLANA STABLECOIN TOKEN TRANSFERS'
  ) }}
  {% set bridge_has_rows = is_bridge_populated('_sc_tt_detected_contracts') %}
{% endif %}

{# Pred filter includes bridge reference so DELETE reaches historical dates on re-backfill.
   Without this, re-triggering detection for an existing contract would INSERT duplicates
   because the DELETE only opens a 4-day window. The bridge subquery extends DELETE
   to all dates for detected contracts — same pattern as EVM's build_chain_event_date_pred_filter. #}
{{ config(
    alias="fact_stablecoin_token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[build_svm_stablecoin_pred_filter(lookback_days, 'block_date', '_sc_tt_detected_contracts')],
    snowflake_warehouse='NEXTGEN_SOLANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_SOLANA_SMALL', 'NEXTGEN_SOLANA_XL')],
    post_hook=[
        "{{ set_clustering_key(['contract_address', 'block_date']) }}",
        "{{ update_metadata_recency('stablecoin_contracts', 'solana_stablecoin_token_transfers', 'GOLD.PROTOCOLS_METADATA.protocol_contracts', enable_var='enable_stablecoin_detection') }}"
    ],
    full_refresh=var("allow_full_refresh_solana_token_transfers", false),
    database="BRONZE",
    schema="SOLANA",
    group="solana"
) }}

{# Bronze layer: UNION of transfers, mint actions, and burn actions for stablecoin tokens.
   Classifies each transfer as 'mint', 'burn', or 'transfer' using premint address lookup.
   Incinerator address: 1nc1nerator11111111111111111111111111111111

   SELF-TRANSFER DECISION: NOT excluded. Matches legacy fact_solana_token_transfers
   and EVM fact_evm_token_transfers. SPL self-transfers can carry semantic meaning
   (token account rebalancing, authority changes). Downstream p2p/filtered models
   apply their own exclusions. See bronze_solana_native_transfers for contrast. #}

{# ADDRESS CASE NOTE: Solana addresses are Base58 and case-sensitive by design.
   from_address, to_address, and contract_address preserve original case from
   Flipside. Joins to gold_protocol_contracts use lower() on both sides because
   the dim lowercases addresses (tracked in #3873). This is intentionally
   different from EVM where all addresses are lowered at Bronze output. #}

with stablecoin_contracts as (
    select contract_address
    from {{ ref('gold_protocol_contracts') }}
    where asset_class = 'stablecoin'
      and is_current = true
),

premint_addresses as (
    select distinct contract_address as premint_address
    from {{ ref('gold_protocol_contracts') }}
    where contract_type = 'premint'
      and is_current = true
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

{# Source 1: SPL token transfers from fact_transfers (excludes native SOL).
   NOTE: fact_transfers has no `succeeded` column (verified via INFORMATION_SCHEMA).
   Flipside's fact_transfers only contains succeeded transactions — failed txs are
   excluded upstream. Mint/burn actions explicitly filter on succeeded = true. #}
spl_transfers as (
    select
        t.block_timestamp,
        t.block_timestamp::date as block_date,
        t.block_id as block_number,
        t.tx_id as transaction_hash,
        t.index as event_index,
        t.tx_from as from_address,
        t.tx_to as to_address,
        t.amount,
        t.mint as contract_address,
        case
            when p_from.premint_address is not null then 'mint'
            when p_to.premint_address is not null then 'burn'
            else 'transfer'
        end as transfer_category,
        t.fact_transfers_id as source_unique_id
    from {{ ref("raw_solana_transfers") }} t
    inner join stablecoin_contracts sc
        on lower(t.mint) = sc.contract_address
    left join premint_addresses p_from
        on lower(t.tx_from) = lower(p_from.premint_address)
    left join premint_addresses p_to
        on lower(t.tx_to) = lower(p_to.premint_address)
    where t.mint != 'So11111111111111111111111111111111111111112'
        and (
            {{ build_date_cte_filter(date_column='t.block_timestamp', lookback_days=lookback_days) }}
            {% if bridge_has_rows %}
            OR lower(t.mint) IN (SELECT contract_address FROM _sc_tt_detected_contracts)
            {% endif %}
        )
),

{# Source 2: Token mint actions (new supply creation).
   Flipside's FACT_TOKEN_MINT_ACTIONS emits mint_amount as a RAW integer
   (lamports-equivalent at the token's `decimal` precision), unlike
   FACT_TRANSFERS.amount which Flipside pre-adjusts. Divide here so the
   bronze `amount` column is consistently decimal-adjusted across the
   three source CTEs (spl/mint/burn). #}
mint_actions as (
    select
        m.block_timestamp,
        m.block_timestamp::date as block_date,
        m.block_id as block_number,
        m.tx_id as transaction_hash,
        m.index as event_index,
        '1nc1nerator11111111111111111111111111111111' as from_address,
        m.token_account as to_address,
        (m.mint_amount / pow(10, m.decimal))::float as amount,
        m.mint as contract_address,
        'mint' as transfer_category,
        m.fact_token_mint_actions_id as source_unique_id
    from {{ ref("raw_solana_token_mint_actions") }} m
    inner join stablecoin_contracts sc
        on lower(m.mint) = sc.contract_address
    where m.succeeded = true
        and (
            {{ build_date_cte_filter(date_column='m.block_timestamp', lookback_days=lookback_days) }}
            {% if bridge_has_rows %}
            OR lower(m.mint) IN (SELECT contract_address FROM _sc_tt_detected_contracts)
            {% endif %}
        )
),

{# Source 3: Token burn actions (supply destruction).
   Anti-join against spl_transfers to prevent double-counting: empirically,
   ~39 burns/day (USDC) appear in BOTH fact_transfers and fact_token_burn_actions
   on the same (tx_id, index). We keep the spl_transfers version and exclude
   the burn_actions duplicate. Mint actions have zero overlap (verified 2026-04-13). #}
burn_actions as (
    select
        b.block_timestamp,
        b.block_timestamp::date as block_date,
        b.block_id as block_number,
        b.tx_id as transaction_hash,
        b.index as event_index,
        b.token_account as from_address,
        '1nc1nerator11111111111111111111111111111111' as to_address,
        (b.burn_amount / pow(10, b.decimal))::float as amount,
        b.mint as contract_address,
        'burn' as transfer_category,
        b.fact_token_burn_actions_id as source_unique_id
    from {{ ref("raw_solana_token_burn_actions") }} b
    inner join stablecoin_contracts sc
        on lower(b.mint) = sc.contract_address
    left join spl_transfers spl
        on b.tx_id = spl.transaction_hash
        and b.index = spl.event_index
        and b.mint = spl.contract_address
    where b.succeeded = true
        and spl.transaction_hash is null
        and (
            {{ build_date_cte_filter(date_column='b.block_timestamp', lookback_days=lookback_days) }}
            {% if bridge_has_rows %}
            OR lower(b.mint) IN (SELECT contract_address FROM _sc_tt_detected_contracts)
            {% endif %}
        )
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
    combined.transaction_hash,
    combined.event_index,
    combined.from_address,
    combined.to_address,
    combined.amount,
    combined.contract_address,
    combined.transfer_category,
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'flipside' as source_system,
    combined.source_unique_id,
    md5(concat_ws('|',
        coalesce(combined.from_address, ''),
        coalesce(combined.to_address, ''),
        coalesce(combined.amount::varchar, ''),
        coalesce(combined.contract_address, ''),
        coalesce(combined.transfer_category, '')
    )) as source_row_hash,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at
from combined
cross join chain_assignment c
