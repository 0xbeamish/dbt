-- depends_on: {{ ref('fact_movevm_token_transfers') }}

{# ============================================================================
   EXECUTION ORDER

   Phase 1 — JINJA RENDERING (execute=True)
     1a. Variable initialization + full refresh protection
     1b. New chain detection → auto-add to fully_backfill_chains
     1c. Bridge table creation: consolidate all backfill targets
     1d. Detection logging
     1e. Config block renders (pred filter references bridge table)

   Phase 2 — PRE-HOOK: USE WAREHOUSE

   Phase 3 — MODEL EXECUTION (inside BEGIN/COMMIT transaction)
     3a. CTAS staging (unpivot → daily flows → carry-forward → running balance)
     3b. DELETE from target WHERE unique_key IN (staging) AND pred_filter
     3c. INSERT INTO target FROM staging
     3d. COMMIT

   Phase 4 — POST-HOOKS: set_clustering_key

   Mirrors models/core/evm/fact_evm_address_balances.sql with one MoveVM-specific
   delta: the unpivot honors fact_movevm_token_transfers.transfer_category so
   mint legs only credit (transfer_category in 'transfer','mint') and burn legs
   only debit (transfer_category in 'transfer','burn'). EVM filters zero-address
   sentinels because mints/burns surface as transfers from/to 0x000…; MoveVM's
   leg-pair macro emits NULL for the absent side, so the category filter is
   sufficient.
   ============================================================================ #}

{# --- Phase 1a: Variable initialization --- #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_movevm_address_balances", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set fully_backfill_contracts = require_string_list(var('fully_backfill_contracts', []), 'fully_backfill_contracts') %}
{% do validate_contract_addresses(fully_backfill_contracts, 'fully_backfill_contracts') %}
{% set fully_backfill_addresses = require_string_list(var('fully_backfill_addresses', []), 'fully_backfill_addresses') %}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}

{# --- Phase 1b: New chain detection (execute-time only) --- #}
{% set detected_new_chains = [] %}
{% if is_incremental() and needs_model_build() %}
    {{ set_detection_warehouse('NEXTGEN_MOVEVM_LARGE') }}

    {%- set existing_chains_query -%}
        SELECT DISTINCT chain FROM {{ this }}
    {%- endset -%}
    {%- set existing_chains = run_query(existing_chains_query).columns[0].values() -%}

    {%- set source_chains_query -%}
        SELECT DISTINCT chain FROM {{ ref('fact_movevm_token_transfers') }}
        WHERE block_date >= DATEADD(day, -{{ lookback_days }}, SYSDATE()::date)
        {%- if only_run_chains | length > 0 %}
        AND chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
    {%- endset -%}
    {%- set source_chains = run_query(source_chains_query).columns[0].values() -%}

    {%- for chain_name in source_chains -%}
        {%- if chain_name not in existing_chains -%}
            {%- do detected_new_chains.append(chain_name) -%}
            {%- do fully_backfill_chains.append(chain_name) -%}
        {%- endif -%}
    {%- endfor -%}
{% endif %}

{# --- Phase 1c: Bridge table — consolidate all backfill targets --- #}
{% if is_incremental() and needs_model_build() %}
    {{ create_backfill_targets_bridge(
        '_ab_backfill_targets',
        fully_backfill_chains,
        fully_backfill_contracts,
        fully_backfill_addresses
    ) }}
{% endif %}

{# --- Phase 1d: Detection logging (only when this model is being built) --- #}
{% if needs_model_build() %}
    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("MOVEVM ADDRESS BALANCES (delete+insert): Detection Summary", info=true) }}
    {{ log("============================================================", info=true) }}
    {%- if only_run_chains | length > 0 %}
    {{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if detected_new_chains | length > 0 %}
    {{ log("  NEW CHAINS (auto-detected): " ~ detected_new_chains | join(", "), info=true) }}
    {%- else %}
    {{ log("  New chains: None detected", info=true) }}
    {%- endif %}
    {%- if fully_backfill_chains | length > 0 %}
    {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if fully_backfill_contracts | length > 0 %}
    {{ log("  BACKFILL CONTRACTS: " ~ fully_backfill_contracts | length ~ " contract_address(es)", info=true) }}
    {%- endif %}
    {%- if fully_backfill_addresses | length > 0 %}
    {{ log("  BACKFILL ADDRESSES: " ~ fully_backfill_addresses | length ~ " address(es)", info=true) }}
    {%- endif %}
    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}
{% endif %}

{# --- Phase 1e: Config block --- #}
{{ config(
    alias="address_balances",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_ab_pred_filter(lookback_days, only_run_chains, backfill_targets_table='_ab_backfill_targets')
    ],
    post_hook=[
        "{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"
    ],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MOVEVM_LARGE', 'NEXTGEN_MOVEVM_2XL')],
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    full_refresh=var("allow_full_refresh_movevm_address_balances", false),
    tags=["movevm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="MOVEVM",
    group="movevm_core"
) }}

-- GOLD.MOVEVM: Unified address token balances — delete+insert strategy
--
-- Computes running cumulative balances from fact_movevm_token_transfers.
-- Each paired/lone transfer is unpivoted into credit/debit, aggregated daily,
-- then accumulated via SUM() OVER() window function.
--
-- transfer_category handling (MoveVM-specific delta from EVM):
--   - 'transfer': both legs (from = debit, to = credit)
--   - 'mint':     only the to leg (from_address is NULL by leg-pair macro)
--   - 'burn':     only the from leg (to_address is NULL)
--
-- Raw on-chain state only (balance_raw). All enrichment in downstream views.
-- Stablecoin supply = WHERE token_asset_class = 'stablecoin' on enriched view.
--
-- TYPING: balance_raw, daily_credits_raw, daily_debits_raw, daily_net_flow_raw
-- are FLOAT for the same reason as EVM: cumulative uint-like sums could exceed
-- NUMBER(38,0) for adversarial contracts. Upstream amount_raw stays NUMBER —
-- the cast happens at the transfer_flows CTE boundary where aggregation begins.

{%- set cte_filter_sql %}
    {{ build_ab_cte_filter(
        lookback_days,
        only_run_chains=only_run_chains,
        backfill_targets_table='_ab_backfill_targets'
    ) }}
{%- endset %}

with source_transfers as (
    select
        artemis_chain_id, chain, vm_type, block_date,
        from_address, to_address, contract_address, amount_raw, transfer_category
    from {{ ref('fact_movevm_token_transfers') }}
    where {{ cte_filter_sql }}
),

-- transfer_category gates which side participates. Mint legs have NULL
-- from_address; burn legs have NULL to_address (set by build_movevm_leg_pair_reconstruction).
-- The IN-clause here is the equivalent of EVM's `!= '0x000…000'` filter.
transfer_flows as (
    select artemis_chain_id, chain, vm_type, block_date,
           to_address as address, contract_address,
           amount_raw::float as flow_raw, 1 as xfer_count
    from source_transfers
    where transfer_category in ('transfer', 'mint')

    union all

    select artemis_chain_id, chain, vm_type, block_date,
           from_address as address, contract_address,
           -1 * amount_raw::float as flow_raw, 1 as xfer_count
    from source_transfers
    where transfer_category in ('transfer', 'burn')
),

daily_flows as (
    select
        artemis_chain_id, chain, vm_type, block_date, address, contract_address,
        sum(case when flow_raw > 0 then flow_raw else 0 end) as daily_credits_raw,
        sum(case when flow_raw < 0 then flow_raw else 0 end) as daily_debits_raw,
        sum(flow_raw) as daily_net_flow_raw,
        sum(xfer_count) as transfer_count
    from transfer_flows
    group by 1, 2, 3, 4, 5, 6
),

{% if is_incremental() %}
-- Carry forward: latest balance for each active (address, contract) from BEFORE
-- the lookback window. Backfill targets excluded (recompute from genesis).
--
-- vm_type='movevm' filter: defensive scoping. Today {{ this }} (GOLD.MOVEVM.ADDRESS_BALANCES)
-- only ever holds movevm rows. Post-#4596 + Phase B sanitization (2026-05-15), aptos +
-- sui both carry a single canonical chains_seed row with vm_type='movevm' — no legacy
-- 'move' variant remaining. The filter is retained as defense-in-depth: if this model
-- is ever consolidated into a multi-VM target, or run alongside other VMs through a
-- shared selection (e.g., a chain that legitimately runs movevm + cosmos, mirroring
-- sei evm + cosmos), the filter prevents accidental cross-VM matches in the prior-
-- balance carry-forward. Same defense applied via only_run_chains in the framework's
-- chain-level selection.
prior_balances as (
    select
        this.artemis_chain_id, this.address, this.contract_address,
        max_by(this.balance_raw, this.block_date) as prior_balance_raw
    from {{ this }} this
    inner join (
        select distinct artemis_chain_id, address, contract_address
        from daily_flows
    ) active
        on this.artemis_chain_id = active.artemis_chain_id
        and this.address = active.address
        and this.contract_address = active.contract_address
    where this.block_date < dateadd(day, -{{ lookback_days }}, sysdate()::date)
        and this.vm_type = 'movevm'
        and not exists (
            select 1 from _ab_backfill_targets bt
            where (bt.backfill_type = 'chain' and bt.backfill_value = this.chain)
               or (bt.backfill_type = 'contract' and bt.backfill_value = this.contract_address)
               or (bt.backfill_type = 'address' and bt.backfill_value = this.address)
        )
    group by 1, 2, 3
),
{% endif %}

final_balances as (
    select
        df.artemis_chain_id, df.chain, df.vm_type, df.block_date,
        df.address, df.contract_address,
        df.daily_credits_raw, df.daily_debits_raw, df.daily_net_flow_raw,
        df.transfer_count,
        {% if is_incremental() %}
        coalesce(pb.prior_balance_raw, 0) +
        {% endif %}
        sum(df.daily_net_flow_raw) over (
            partition by df.artemis_chain_id, df.address, df.contract_address
            order by df.block_date
            rows unbounded preceding
        ) as balance_raw
    from daily_flows df
    {% if is_incremental() %}
    left join prior_balances pb
        on df.artemis_chain_id = pb.artemis_chain_id
        and df.address = pb.address
        and df.contract_address = pb.contract_address
    {% endif %}
)

select * from final_balances
