-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Chain-presence detection OMITTED — target has no `chain` column (chainless
   cross-chain protocol rollup), so SELECT DISTINCT chain FROM {{ this }} would
   parse-fail. Source-CTE chain scope still respects only_run_chains via
   build_chain_in_clause on the labeled view's `chain` column. #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# --- Pure protocol grain (Phase 5 reshape; chainless cross-chain rollup) ---
   Cross-chain protocol-entity rollup over the materialized chain × protocol
   cube. Aggregates all of a protocol's contracts across all contributing
   chains. Sibling of agg_daily_evm_transfer_metrics_chain_protocol minus the
   `chain` dim (cross-chain collapse).

   `_filtered` semantic (transfer_type COLLAPSED — filter cube-baked):
   `amount_usd_legacy > 0 AND labeled_transfer_type NOT IN ('mint','burn')`.
   `_filtered` DAU = STRICT-A.

   Native-denominated metrics OMITTED — pure protocol grain aggregates across
   contracts AND across chains. A protocol may ship the same token on multiple
   chains plus multiple token kinds (Tether → USDT on Ethereum/Arbitrum/Base +
   EURT + XAUT). Summing native across this would mix both denomination (USD vs
   EUR vs gold-oz) AND chain (no single "native" per protocol).

   Chainless DELETE pred — `build_chain_date_range_pred_filter(target_has_chain_column=false)`
   emits a date-only predicate (no chain OR / chain AND clauses). Partial-chain
   runs (only_run_chains restricted) produce INCOMPLETE cross-chain protocol
   rollups in the lookback window — the cube's invariant ("each row = one
   protocol's full activity across all in-scope chains for that date") only
   holds when ALL enabled chains' data is staged. Operators running with
   only_run_chains for a subset should expect partial-rollup output until a
   full-cross-chain run replaces the affected dates. Full-refresh is the safe
   re-mat path for cross-chain shape correction.

   The chainless row carries contributing_chains metadata so consumers can see
   exactly which chain-bearing rows contributed to the collapsed metric. Distinct
   counts are chain-scoped: unique_senders is effectively distinct (chain,
   address), inherited by summing the chain-bearing cube. #}

{{ config(
    alias="daily_transfer_metrics_protocol",
    enabled=true,
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_range_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            start_date=backfill_start_date,
            end_date=backfill_end_date,
            target_has_chain_column=false
        )
    ],
    cluster_by=["block_date", "artemis_protocol_id"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'transfer_metrics_protocol',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_daily_metrics", false),
    on_schema_change="fail",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "entity_grain", "chainless", "phase5", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 5 reshape — pure protocol grain cube (chainless cross-chain rollup).
-- WIDE-CUBE design — paired `_observed` + `_filtered` for transfer_volume_usd /
-- transfer_count / unique_senders. Derived from the chain-bearing protocol cube.

with daily_metrics as (
    select
        block_date,
        artemis_protocol_id,
        max(protocol_code) as protocol_code,
        max(protocol_name) as protocol_name,

        sum(transfer_volume_usd_observed) as transfer_volume_usd_observed,
        sum(transfer_count_observed) as transfer_count_observed,
        sum(unique_transactions) as unique_transactions,
        sum(unique_senders_observed) as unique_senders_observed,
        sum(unique_receivers) as unique_receivers,

        sum(transfer_volume_usd_filtered) as transfer_volume_usd_filtered,
        sum(transfer_count_filtered) as transfer_count_filtered,
        sum(unique_senders_filtered) as unique_senders_filtered,

        sum(mint_volume_usd) as mint_volume_usd,
        sum(burn_volume_usd) as burn_volume_usd,
        sum(release_volume_usd) as release_volume_usd,
        sum(deposit_volume_usd) as deposit_volume_usd,

        array_agg(distinct chain) within group (order by chain) as contributing_chains
    from {{ ref('agg_daily_evm_transfer_metrics_chain_protocol') }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
        {%- if backfill_start_date is not none and backfill_end_date is not none %}
        or (block_date >= date '{{ backfill_start_date }}'
            and block_date <= date '{{ backfill_end_date }}')
        {%- endif %}
    )
    {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains) }}
    {%- endif %}
    group by 1, 2
),

scoped as (
    select
        *,
        array_size(contributing_chains) as contributing_chain_count,
        case
            when array_size(contributing_chains) = 0 then 'no_chains'
            else 'evm_chains:' || array_to_string(contributing_chains, ',')
        end as chain_scope_label,
        md5(array_to_string(contributing_chains, '|')) as chain_scope_hash
    from daily_metrics
)

select
    block_date,
    artemis_protocol_id,
    protocol_code,
    protocol_name,
    contributing_chains,
    contributing_chain_count,
    chain_scope_label,
    chain_scope_hash,

    transfer_volume_usd_observed,
    transfer_count_observed,
    unique_transactions,
    unique_senders_observed,
    unique_receivers,

    transfer_volume_usd_filtered,
    transfer_count_filtered,
    unique_senders_filtered,

    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    -- Hash-key tuple: (block_date, artemis_protocol_id). protocol_code / protocol_name
    -- excluded — SCD2 display per Bolton I6.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_protocol_id, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_senders_filtered::varchar, '0'),
        coalesce(chain_scope_hash, ''),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from scoped
