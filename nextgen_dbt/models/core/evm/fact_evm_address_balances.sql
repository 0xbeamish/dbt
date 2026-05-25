-- depends_on: {{ ref('fact_evm_token_transfers') }}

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
   ============================================================================ #}

{# --- Phase 1a: Variable initialization --- #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_address_balances", false) %}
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
    {{ set_detection_warehouse('NEXTGEN_EVM_LARGE') }}

    {%- set existing_chains_query -%}
        SELECT DISTINCT chain FROM {{ this }}
    {%- endset -%}
    {%- set existing_chains = run_query(existing_chains_query).columns[0].values() -%}

    {%- set source_chains_query -%}
        SELECT DISTINCT chain FROM {{ ref('fact_evm_token_transfers') }}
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
{# Both CTE filter and pred filter reference this single temp table.
   Created even when empty so downstream subqueries never hit a missing table. #}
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
    {{ log("ADDRESS BALANCES (delete+insert): Detection Summary", info=true) }}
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
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_address_balances", false),
    tags=["evm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

-- GOLD.EVM: Unified address token balances — delete+insert strategy
--
-- Computes running cumulative balances from fact_evm_token_transfers.
-- Each transfer is unpivoted into credit/debit, aggregated daily, then
-- accumulated via SUM() OVER() window function.
--
-- Raw on-chain state only (balance_raw). All enrichment in downstream views.
-- Stablecoin supply = WHERE token_asset_class = 'stablecoin' on enriched view.
--
-- TYPING: balance_raw, daily_credits_raw, daily_debits_raw, daily_net_flow_raw
-- are FLOAT. Cumulative uint256 sums structurally exceed Snowflake's NUMBER(38,0)
-- cap (~10^38) for adversarial contracts. FLOAT (range ~10^308, ~15-17 sig figs)
-- is exact for every legitimate token (totalSupply ≤ 10^33, covers stablecoins,
-- RWAs, governance, SHIB-scale memes) and degrades gracefully for adversarial
-- values — which are already non-exact upstream (9.3K rows/month saturate at
-- NUMBER(38,0) in fact_evm_token_transfers.amount_raw). Upstream amount_raw
-- stays NUMBER(38,0) — the cast happens at the transfer_flows CTE boundary
-- where aggregation begins.

{%- set cte_filter_sql %}
    {{ build_ab_cte_filter(
        lookback_days,
        only_run_chains=only_run_chains,
        backfill_targets_table='_ab_backfill_targets'
    ) }}
{%- endset %}

-- Single scan of token_transfers, then unpivot into credit/debit flows.
-- FLOAT cast at the aggregation boundary — see TYPING note in header comment.
with source_transfers as (
    -- amount_raw IS NOT NULL: per the token-transfer extraction contract
    -- (macros/config/token_transfer_extraction_config.sql), upstream intentionally
    -- keeps rows where try_to_number overflows so the extraction_coverage test can
    -- monitor NULL rates. Downstream consumers doing arithmetic must filter — a
    -- coalesce-to-0 would silently invent a zero-value transfer that didn't happen.
    select
        artemis_chain_id, chain, vm_type, block_date,
        from_address, to_address, contract_address, amount_raw
    from {{ ref('fact_evm_token_transfers') }}
    where {{ cte_filter_sql }}
        and amount_raw is not null
),

transfer_flows as (
    select artemis_chain_id, chain, vm_type, block_date,
           to_address as address, contract_address,
           amount_raw::float as flow_raw, 1 as xfer_count
    from source_transfers
    where to_address != '0x0000000000000000000000000000000000000000'

    union all

    select artemis_chain_id, chain, vm_type, block_date,
           from_address as address, contract_address,
           -1 * amount_raw::float as flow_raw, 1 as xfer_count
    from source_transfers
    where from_address != '0x0000000000000000000000000000000000000000'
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
