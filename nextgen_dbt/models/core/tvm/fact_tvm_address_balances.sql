-- depends_on: {{ ref('fact_tvm_token_transfers') }}

{# ============================================================================
   EXECUTION ORDER (mirrors fact_evm_address_balances)

   Phase 1 — JINJA RENDERING (execute=True)
     1a. Variable initialization + full refresh protection
     1b. New chain detection → auto-add to fully_backfill_chains
     1c. Bridge table creation (preserve_case=true for case-sensitive jetton addrs)
     1d. Detection logging
     1e. Config block renders (pred filter references bridge table)

   Phase 2 — PRE-HOOK: USE WAREHOUSE NEXTGEN_TON_LARGE (or 2XL on full refresh)

   Phase 3 — MODEL EXECUTION (inside BEGIN/COMMIT transaction)
     3a. CTAS staging (unpivot → daily flows → carry-forward → running balance)
     3b. DELETE from target WHERE unique_key IN (staging) AND pred_filter
     3c. INSERT INTO target FROM staging
     3d. COMMIT

   Phase 4 — POST-HOOKS: set_clustering_key
   ============================================================================ #}

{# --- Phase 1a: Variable initialization --- #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_tvm_address_balances", false) %}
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
    {{ set_detection_warehouse('NEXTGEN_TON_LARGE') }}

    {%- set existing_chains_query -%}
        SELECT DISTINCT chain FROM {{ this }}
    {%- endset -%}
    {%- set existing_chains = run_query(existing_chains_query).columns[0].values() -%}

    {%- set source_chains_query -%}
        SELECT DISTINCT chain FROM {{ ref('fact_tvm_token_transfers') }}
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

{# --- Phase 1c: Bridge table — preserve_case=true so case-sensitive jetton
       master / wallet addresses are matched verbatim. Same case-discipline
       as bronze_protocol_contracts (gates LOWER() on vm_type). --- #}
{% if is_incremental() and needs_model_build() %}
    {{ create_backfill_targets_bridge(
        '_ab_backfill_targets',
        fully_backfill_chains,
        fully_backfill_contracts,
        fully_backfill_addresses,
        preserve_case=true
    ) }}
{% endif %}

{# --- Phase 1d: Detection logging (only when this model is being built) --- #}
{% if needs_model_build() %}
    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("TVM ADDRESS BALANCES (delete+insert): Detection Summary", info=true) }}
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
{# Disabled: GOLD.TVM.ADDRESS_BALANCES never existed in prod; the Dagster job
   never ran this model. Downstream views (enriched/labeled/current) are also
   disabled. Re-enable when the upstream TVM address-balances job ships.
   Tracking: https://github.com/artemis-xyz/dbt/issues/4809 #}
{{ config(
    enabled=false,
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
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_TON_LARGE', 'NEXTGEN_TON_2XL')],
    snowflake_warehouse='NEXTGEN_TON_LARGE',
    full_refresh=var("allow_full_refresh_tvm_address_balances", false),
    tags=["tvm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="TVM",
    group="tvm_core"
) }}

{# GOLD.TVM: Unified address jetton balances — delete+insert strategy.

   Computes daily-grain running cumulative balances from
   fact_tvm_token_transfers. Each transfer is unpivoted into credit/debit
   legs, aggregated daily, then accumulated via SUM() OVER() window.

   PARITY WITH LEGACY (ton.prod_core.ez_ton_address_balances_by_token):
     End-of-day balance equality holds. Legacy stores per-event balances;
     this base table stores per-day. Collapse: legacy
     MAX_BY(balance_token, block_timestamp) GROUP BY date
       == nextgen balance_native at end-of-day.
     The dim_ton_current_balances semantic (per-day collapse) is exactly
     what this model lands at base.

     Known by-design deltas:
       (a) Multi-leg jetton routing (~0.6%): nextgen bronze preserves
           multi-leg events; legacy QUALIFY-tx-hash dedups them. Nextgen
           balances will diverge for the small subset of multi-hop addresses.
       (b) Precision: legacy ::float vs nextgen NUMBER(38,18). For most
           addresses identical at 6-decimal display.

   COLUMN-NAME SEMANTICS vs EVM:
     EVM stores balance_raw (uint256 integer cast to FLOAT) and computes
     balance_native at the enriched view via /pow(10, decimals).
     TVM bronze pre-decimal-adjusts to NUMBER(38,18) per the
     amount_raw/pow(10, decimals) hard rule, so this base table writes
     the EVM-equivalent _native column directly. No _raw layer exists
     for TVM. Enriched view adds _usd by joining daily prices.

   BURN/MINT SENTINEL:
     EVM uses 0x0000…0000. TVM bronze sets from_address=NULL on mints
     and to_address=NULL on burns. Filters below skip the NULL leg in
     each direction so mints credit recipient and burns debit sender —
     same semantic as legacy. #}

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
        from_address, to_address, contract_address, amount
    from {{ ref('fact_tvm_token_transfers') }}
    where {{ cte_filter_sql }}
),

transfer_flows as (
    {# Credit leg — drop burns (to_address NULL set at TVM bronze). #}
    select artemis_chain_id, chain, vm_type, block_date,
           to_address as address, contract_address,
           amount::number(38, 18) as flow_native, 1 as xfer_count
    from source_transfers
    where to_address is not null

    union all

    {# Debit leg — drop mints (from_address NULL set at TVM bronze). #}
    select artemis_chain_id, chain, vm_type, block_date,
           from_address as address, contract_address,
           (-1 * amount)::number(38, 18) as flow_native, 1 as xfer_count
    from source_transfers
    where from_address is not null
),

daily_flows as (
    select
        artemis_chain_id, chain, vm_type, block_date, address, contract_address,
        sum(case when flow_native > 0 then flow_native else 0 end) as daily_credits_native,
        sum(case when flow_native < 0 then flow_native else 0 end) as daily_debits_native,
        sum(flow_native) as daily_net_flow_native,
        sum(xfer_count) as transfer_count
    from transfer_flows
    group by 1, 2, 3, 4, 5, 6
),

{% if is_incremental() %}
{# Carry forward: latest balance for each active (address, contract) from
   BEFORE the lookback window. Backfill targets excluded (recompute from
   genesis). Mirrors fact_evm_address_balances pattern exactly. #}
prior_balances as (
    select
        this.artemis_chain_id, this.address, this.contract_address,
        max_by(this.balance_native, this.block_date) as prior_balance_native
    from {{ this }} this
    inner join (
        select distinct artemis_chain_id, address, contract_address
        from daily_flows
    ) active
        on this.artemis_chain_id = active.artemis_chain_id
        and this.address = active.address
        and this.contract_address = active.contract_address
    where this.block_date < dateadd(day, -{{ lookback_days }}, sysdate()::date)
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
        df.daily_credits_native, df.daily_debits_native, df.daily_net_flow_native,
        df.transfer_count,
        {% if is_incremental() %}
        coalesce(pb.prior_balance_native, 0) +
        {% endif %}
        sum(df.daily_net_flow_native) over (
            partition by df.artemis_chain_id, df.address, df.contract_address
            order by df.block_date
            rows unbounded preceding
        ) as balance_native
    from daily_flows df
    {% if is_incremental() %}
    left join prior_balances pb
        on df.artemis_chain_id = pb.artemis_chain_id
        and df.address = pb.address
        and df.contract_address = pb.contract_address
    {% endif %}
)

select * from final_balances
