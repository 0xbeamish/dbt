-- depends_on: {{ ref('fact_evm_token_transfers') }}

{# ============================================================================
   MERGE VARIANT — parallel test alongside delete+insert

   Same model SQL as fact_evm_address_balances.sql but with:
     - incremental_strategy="merge"
     - unique_key includes all 4 grain columns
     - alias writes to address_balances_merge (separate target table)

   The pred filter macro is the SAME — dbt places it in the MERGE ON clause
   instead of the DELETE WHERE clause. The dbt_internal_dest alias works
   in both contexts (Snowflake aliases are case-insensitive).
   ============================================================================ #}

{# --- Phase 1a: Variable initialization --- #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_address_balances", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set fully_backfill_contracts = var('fully_backfill_contracts', []) %}
{% set fully_backfill_addresses = var('fully_backfill_addresses', []) %}
{%- set only_run_chains = var('only_run_chains', []) -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = address_balances_enabled_chains() -%}
{%- endif -%}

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

{# --- Phase 1c: Bridge table --- #}
{% if is_incremental() and needs_model_build() %}
    {{ create_backfill_targets_bridge(
        '_ab_merge_backfill_targets',
        fully_backfill_chains,
        fully_backfill_contracts,
        fully_backfill_addresses
    ) }}
{% endif %}

{# --- Phase 1d: Detection logging (only when this model is being built) --- #}
{% if needs_model_build() %}
    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("ADDRESS BALANCES (merge): Detection Summary", info=true) }}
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

{# --- Phase 1e: Config block — MERGE strategy --- #}
{{ config(
    alias="address_balances_merge",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date", "address", "contract_address"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_ab_pred_filter(lookback_days, only_run_chains, backfill_targets_table='_ab_merge_backfill_targets')
    ],
    post_hook=[
        "{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"
    ],
    tmp_relation_type="table",
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    enabled=false,
    full_refresh=var("allow_full_refresh_evm_address_balances", false),
    tags=["evm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

-- GOLD.EVM: Unified address token balances — MERGE strategy variant
--
-- Same computation as fact_evm_address_balances (delete+insert) but uses
-- MERGE with 4-column unique key for targeted row updates.
-- Writes to address_balances_merge for A/B testing.

{%- set cte_filter_sql %}
    {{ build_ab_cte_filter(
        lookback_days,
        only_run_chains=only_run_chains,
        backfill_targets_table='_ab_merge_backfill_targets'
    ) }}
{%- endset %}

with source_transfers as (
    select
        artemis_chain_id, chain, vm_type, block_date,
        from_address, to_address, contract_address, amount_raw
    from {{ ref('fact_evm_token_transfers') }}
    where {{ cte_filter_sql }}
      and amount_raw < 1e30
),

transfer_flows as (
    select artemis_chain_id, chain, vm_type, block_date,
           to_address as address, contract_address,
           amount_raw as flow_raw, 1 as xfer_count
    from source_transfers
    where to_address != '0x0000000000000000000000000000000000000000'

    union all

    select artemis_chain_id, chain, vm_type, block_date,
           from_address as address, contract_address,
           -1 * amount_raw as flow_raw, 1 as xfer_count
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
            select 1 from _ab_merge_backfill_targets bt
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
