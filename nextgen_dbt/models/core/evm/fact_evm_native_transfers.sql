{% set lookback_days = get_lookback_days() %}

{# Rollout gate — default to native_transfers_enabled_chains(); runtime var wins.
   Mirrors the address_balances_enabled_chains() pattern. Remove the macro once all chains
   are validated (same lifecycle as token_transfers_enabled_chains did). #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = native_transfers_enabled_chains() -%}
{%- endif -%}

{# Force-backfill var — OR-widens the CTE and DELETE predicate to include all history for
   named chains (e.g. when a chain switches from tx_value → traces source and requires a
   full-history rewrite). Mirrors the fully_backfill_chains pattern in fact_evm_token_transfers. #}
{%- set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') -%}
{%- do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') -%}

{# Derive the list of trace-enabled chain names from evm_chains_config(). Same idiom as
   build_evm_union_all_sql — Jinja is the single source of truth for which chains are in
   which fact tables. Eventually this should move to a control/config table so it's SQL-
   queryable without reading code, but for now the consumer reads the macro directly. #}
{%- set trace_enabled_chain_names = [] -%}
{%- for c in evm_chains_config() -%}
    {%- if 'traces' in c.enabled_facts -%}
        {%- do trace_enabled_chain_names.append(c.name) -%}
    {%- endif -%}
{%- endfor -%}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='GOLD', schema='EVM', identifier='native_transfers') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    alias="native_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_pred_filter(lookback_days, fully_backfill_chains=fully_backfill_chains, only_run_chains=only_run_chains, date_column='block_date')
    ],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
    database="GOLD",
    schema="EVM",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_evm_native_transfers", false),
    group="evm_core"
) }}

-- CORE.EVM: EVM native token transfers (ETH / BNB / AVAX / TRX / ...).
--
-- CAPABILITY-DRIVEN SOURCE SELECTION
-- Each chain contributes exactly one primary native-transfer source, plus its gas fee stream:
--   • chains with 'traces' in evm_chains_config().enabled_facts → fact_evm_traces (comprehensive)
--   • chains without it                                        → fact_evm_transactions.value
-- The selector is Jinja-rendered from evm_chains_config() at parse time (see the
-- `trace_enabled_chain_names` loop above) — same idiom as build_evm_union_all_sql.
-- When a chain later enables traces, flipping 'traces' into its enabled_facts list and
-- rerunning is all that's needed; no other code change in this model.
--
-- Ethereum genesis (block 0, 2015-07-29, 8,893 allocations) is covered because
-- bronze_ethereum_genesis_traces synthesizes trace-shaped rows that flow through
-- silver_ethereum_traces → gold_ethereum_traces → fact_evm_traces. No special path here.
--
-- PRICING
-- Joins daily_token_prices_by_id (keyed on coingecko_id, date). Pre-CoinGecko-feed dates
-- (e.g., Ethereum 2015-07-29) are covered by the coingecko_price_overrides_seed which
-- UNIONs into silver_coingecko_token_unified upstream.
--
-- INCREMENTAL STRATEGY
-- delete+insert with a date-lookback window (partition-level rewrite on (artemis_chain_id,
-- block_date)). source_row_hash composes the upstream row hash with the price component, so
-- upstream corrections and late-landing price updates land naturally on any run whose
-- lookback covers the corrected date. Aligns with fact_evm_token_transfers — cheaper than
-- MERGE for date-partitioned EVM facts, and the partition DELETE trivially subsumes the
-- multiple source rows (trace / tx_value / gas_fee) that can coexist per transaction.
--
-- BACKFILL
-- When a chain switches source (tx_value → traces), its entire history must be rewritten.
-- Pass fully_backfill_chains to OR-widen both the CTE staging window and the DELETE predicate
-- to cover all historical dates for the named chains:
--   dbt run -s fact_evm_native_transfers --vars '{"only_run_chains": ["<chain>"], "fully_backfill_chains": ["<chain>"]}'
-- The schema change (adding `chain` column) requires a one-time full-refresh:
--   dbt run -s fact_evm_native_transfers --vars '{"allow_full_refresh_evm_native_transfers": true}' --full-refresh

with chain_metadata as (
    select
        artemis_chain_id,
        chain,
        vm_type,
        gas_token_coingecko_id as coingecko_id_for_pricing,
        native_token_contract_address,
        gas_token_symbol as native_token_symbol,
        gas_token_decimals as native_token_decimals
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

native_transfers_from_traces as (
    -- Primary native transfers for chains that publish traces.
    -- No explicit chain-list filter needed: fact_evm_traces only receives per-chain gold traces
    -- models that were registered in evm_chains_config() with 'traces' in enabled_facts, so
    -- any row here is already from a trace-enabled chain. is_native_transfer_from_trace filters
    -- to tx_succeeded AND trace_succeeded AND type NOT IN (DELEGATECALL, STATICCALL) AND value > 0.
    select
        t.block_timestamp,
        t.block_date,
        t.block_number,
        t.transaction_hash,
        t.transaction_index,
        -1 as event_index,
        t.trace_index,
        t.from_address,
        t.to_address,
        t.value_precise_raw::float as amount_raw,
        t.value_precise_raw::float / pow(10, c.native_token_decimals) as amount_native,
        t.artemis_chain_id,
        c.vm_type,
        t.source_system,
        t.ingested_at,
        t.source_row_hash,
        c.native_token_contract_address as contract_address,
        c.native_token_symbol,
        c.coingecko_id_for_pricing,
        'trace' as native_transfer_source,
        c.chain as chain
    from {{ ref("fact_evm_traces") }} t
    inner join chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where t.is_native_transfer_from_trace = true
        and c.chain in ({% for n in only_run_chains %}'{{ n }}'{% if not loop.last %}, {% endif %}{% endfor %})
        and (
            {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
            {%- if fully_backfill_chains | length > 0 %}
            or lower(c.chain) in ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
            {%- endif %}
        )
),

native_transfers_from_transactions as (
    -- Fallback source for chains that don't publish traces (tron, abstract, plume, soneium, tempo, ...).
    -- Excludes trace-enabled chains explicitly to avoid 2× overcount against native_transfers_from_traces.
    -- The chain list is rendered from evm_chains_config().enabled_facts at parse time — same
    -- idiom as build_evm_union_all_sql. When a chain flips to trace-enabled, it disappears from
    -- this CTE on next run and starts flowing through native_transfers_from_traces.
    select
        t.block_timestamp,
        t.block_date,
        t.block_number,
        t.transaction_hash,
        t.transaction_index,
        -1 as event_index,
        -1 as trace_index,
        t.from_address,
        t.to_address,
        t.value::float as amount_raw,
        t.value::float / pow(10, c.native_token_decimals) as amount_native,
        t.artemis_chain_id,
        -- Hardcoded 'evm' literal: fact_evm_transactions deployed schema
        -- pre-#5088 does not carry vm_type yet. Every row in this CTE is
        -- EVM-only (filtered to native_transfers_enabled_chains() which is
        -- EVM-exclusive). Hardcode avoids a cascade FR across 23 per-chain
        -- transactions tables. Sibling native_transfers_from_traces CTE
        -- gets vm_type via c.vm_type from chain_metadata — same effective
        -- value, different path. Source: 2026-05-24 Dagster run 44711983
        -- failed with `invalid identifier 'T.VM_TYPE'` post-#5088 merge.
        'evm'::varchar as vm_type,
        -- source_system also added to gold_schema in #5088 but the deployed
        -- fact_evm_transactions table doesn't carry it yet. NULL'd here
        -- (column is informational provenance; no NOT NULL contract in
        -- schema.yml). Upgrades to a real value once the upstream per-chain
        -- transactions tables get cascade FR'd to add source_system.
        null::varchar as source_system,
        t.ingested_at,
        t.source_row_hash,
        c.native_token_contract_address as contract_address,
        c.native_token_symbol,
        c.coingecko_id_for_pricing,
        'tx_value' as native_transfer_source,
        c.chain as chain
    from {{ ref("fact_evm_transactions") }} t
    inner join chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where
        c.chain in ({% for n in only_run_chains %}'{{ n }}'{% if not loop.last %}, {% endif %}{% endfor %})
        {%- if trace_enabled_chain_names | length > 0 %}
        and c.chain not in ({% for n in trace_enabled_chain_names %}'{{ n }}'{% if not loop.last %}, {% endif %}{% endfor %})
        {%- endif %}
        and t.value > 0
        and t.to_address is not null
        and t.to_address != '0x0000000000000000000000000000000000000000'
        and t.from_address != t.to_address
        and (
            {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
            {%- if fully_backfill_chains | length > 0 %}
            or lower(c.chain) in ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
            {%- endif %}
        )
),

gas_fees as (
    -- Gas fees apply to every chain regardless of trace capability.
    -- is_gas_fee = (gas_used > 0 AND gas_price IS NOT NULL). See _all/fact_evm_transactions.sql.
    -- Gas price is standardized to Wei at Bronze (providers vary: Flipside=Gwei, Dune=Wei, etc.).
    select
        t.block_timestamp,
        t.block_date,
        t.block_number,
        t.transaction_hash,
        t.transaction_index,
        -1 as event_index,
        -1 as trace_index,
        t.from_address,
        -- Gas fees have no natural recipient (accrue to validator, not tx.to_address); upstream
        -- is NULL on contract-creation txs. Zero-address sentinel matches legacy Goldsky convention.
        '0x0000000000000000000000000000000000000000' as to_address,
        (t.gas_used * t.gas_price::float) as amount_raw,
        (t.gas_used * t.gas_price::float) / pow(10, c.native_token_decimals) as amount_native,
        t.artemis_chain_id,
        -- Hardcoded 'evm' literal — same rationale as native_transfers_from_transactions CTE.
        'evm'::varchar as vm_type,
        -- source_system NULL'd — same rationale as the from_transactions CTE.
        null::varchar as source_system,
        t.ingested_at,
        t.source_row_hash,
        c.native_token_contract_address as contract_address,
        c.native_token_symbol,
        c.coingecko_id_for_pricing,
        'gas_fee' as native_transfer_source,
        c.chain as chain
    from {{ ref("fact_evm_transactions") }} t
    inner join chain_metadata c
        on t.artemis_chain_id = c.artemis_chain_id
    where t.is_gas_fee = true
        and c.chain in ({% for n in only_run_chains %}'{{ n }}'{% if not loop.last %}, {% endif %}{% endfor %})
        and (
            {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
            {%- if fully_backfill_chains | length > 0 %}
            or lower(c.chain) in ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
            {%- endif %}
        )
),

native_prices as (
    -- daily_token_prices_by_id is keyed by (coingecko_id, date) — correct key for native tokens.
    -- Override rows (e.g., 2015-07-29 ethereum $0.31) are UNION'd in at silver_coingecko_token_unified.
    select
        p.date,
        p.coingecko_id,
        p.price
    from {{ ref("daily_token_prices_by_id") }} p
    where p.date < to_date(sysdate())  -- Exclude today (incomplete pricing data)
),

all_native_transfers as (
    select * from native_transfers_from_traces
    union all
    select * from native_transfers_from_transactions
    union all
    select * from gas_fees
),

native_transfers_with_pricing as (
    select
        nt.block_timestamp,
        nt.block_date,
        nt.block_number,
        nt.transaction_hash,
        nt.transaction_index,
        nt.event_index,
        nt.trace_index,
        nt.contract_address,
        nt.from_address,
        nt.to_address,
        nt.amount_raw::float as amount_raw,
        nt.amount_native::float as amount_native,
        -- Dimensional note: amount_NATIVE (whole tokens) × price (USD/whole token) = USD.
        -- Multiplying amount_raw (Wei) here produces a 10^18-inflated number — earlier bug.
        nt.amount_native::float * coalesce(np.price, 0) as amount_usd,
        coalesce(np.price, 0) as price_usd,
        coalesce(nt.native_token_symbol, 'UNKNOWN') as token_symbol,
        'native' as transfer_type,
        false as is_mint,
        false as is_burn,
        nt.native_transfer_source,
        nt.chain,
        nt.artemis_chain_id,
        nt.vm_type,
        nt.source_system,
        nt.ingested_at,
        nt.source_row_hash as upstream_source_row_hash,
        md5(concat_ws('|',
            nt.source_row_hash,
            {{ normalize_numeric_for_hash('np.price', precision=18) }}
        )) as source_row_hash
    from all_native_transfers nt
    left join native_prices np
        on nt.block_date = np.date
        and nt.coingecko_id_for_pricing = np.coingecko_id
    where nt.block_date < to_date(sysdate())
        and nt.amount_raw > 0
        and (
            {{ build_date_cte_filter(date_column='nt.block_date', lookback_days=lookback_days) }}
            {%- if fully_backfill_chains | length > 0 %}
            or lower(nt.chain) in ({{ "'" ~ (fully_backfill_chains | map('lower') | list | join("', '")) ~ "'" }})
            {%- endif %}
        )
)

select
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    transaction_index,
    event_index,
    trace_index,
    contract_address,
    from_address,
    to_address,
    amount_raw,
    amount_native,
    amount_usd,
    price_usd,
    token_symbol,
    transfer_type,
    is_mint,
    is_burn,
    native_transfer_source,
    chain,
    -- Classification columns (NULL for native transfers — apply to token transfers only,
    -- included for UNION compatibility with fact_evm_enriched_token_transfers).
    -- is_circulating semantics are computed at-join in enriched views (the codebase-wide
    -- pattern — see vw_evm_token_transfers_enriched / vw_movevm_*_enriched / vw_svm_*_enriched
    -- / vw_xrpl_*_enriched / vw_nearvm_*_enriched / vw_tvm_*_enriched). Not baked here.
    false as is_from_reserve_address,
    false as is_to_reserve_address,
    null::varchar as from_address_type,
    null::varchar as from_address_subtype,
    null::varchar as to_address_type,
    null::varchar as to_address_subtype,
    null::varchar as transfer_classification,
    false as is_supply_increase_mint,
    false as is_supply_increase_release,
    false as is_supply_decrease_burn,
    false as is_supply_decrease_deposit,
    null::varchar as event_name,
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    source_row_hash
from native_transfers_with_pricing
