-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=49) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# --- Phase 1.9 weekly rollup of agg_daily_evm_transfer_metrics_protocol (Phase 5 entity-family sibling) ---
   Cross-chain protocol-entity rollup at weekly grain. Additive metrics SUM from the daily
   sibling cube; distinct-count metrics (unique_senders, unique_receivers) recompute fresh
   against vw_evm_token_transfers_labeled at the rollup grain per §A5 ratification — DIRECT
   -from-labeled-view avoids sum-of-distinct double-count.

   §1.4 detection bridge OMITTED (rollup cubes). Native-denominated metrics OMITTED — pure
   protocol grain aggregates across contracts AND across chains (mixed denomination + chain).
   Same rationale as the daily sibling.

   Chainless DELETE pred — `build_chain_date_range_pred_filter(target_has_chain_column=false)`
   emits a date-only predicate (no chain OR / chain AND clauses). Partial-chain runs
   produce INCOMPLETE cross-chain protocol rollups in the lookback window; same operational
   stance as the daily sibling — full-refresh is the safe re-mat path for cross-chain shape
   correction.

   only_run_chains still applies at the labeled-view source filter (chain column exists on
   the source even though target is chainless) — restricts both the additive lookup against
   the daily cube (where it controls staging scope via build_chain_in_clause on the daily's
   `chain` column) and the fresh_dau labeled-view scan. #}

{{ config(
    alias="weekly_transfer_metrics_protocol",
    enabled=false,
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_range_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            date_column='week_start_date',
            target_has_chain_column=false
        )
    ],
    cluster_by=["week_start_date", "artemis_protocol_id"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'weekly_transfer_metrics_protocol',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection',
            cadence='weekly'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_weekly_metrics", false),
    on_schema_change="fail",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "entity_grain", "chainless", "weekly", "phase5", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- depends_on: {{ ref('agg_weekly_evm_transfer_metrics_chain_protocol') }}

with weekly_metrics as (
    select
        week_start_date,
        artemis_protocol_id,
        max(protocol_code) as protocol_code,
        max(protocol_name) as protocol_name,

        sum(transfer_volume_usd_observed) as transfer_volume_usd_observed,
        sum(transfer_volume_usd_filtered) as transfer_volume_usd_filtered,
        sum(transfer_count_observed) as transfer_count_observed,
        sum(transfer_count_filtered) as transfer_count_filtered,
        sum(unique_transactions) as unique_transactions,
        sum(unique_senders_observed) as unique_senders_observed,
        sum(unique_receivers) as unique_receivers,

        sum(mint_volume_usd) as mint_volume_usd,
        sum(burn_volume_usd) as burn_volume_usd,
        sum(release_volume_usd) as release_volume_usd,
        sum(deposit_volume_usd) as deposit_volume_usd,

        max(data_through_date) as data_through_date,
        array_agg(distinct chain) within group (order by chain) as contributing_chains
    from {{ ref('agg_weekly_evm_transfer_metrics_chain_protocol') }}
    where (
        {{ build_date_cte_filter(date_column='week_start_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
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
    from weekly_metrics
)

select
    week_start_date,
    artemis_protocol_id,
    protocol_code,
    protocol_name,
    contributing_chains,
    contributing_chain_count,
    chain_scope_label,
    chain_scope_hash,

    transfer_volume_usd_observed,
    transfer_volume_usd_filtered,
    transfer_count_observed,
    transfer_count_filtered,
    unique_transactions,
    unique_senders_observed,
    unique_receivers,
    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    -- Hash-key tuple: (week_start_date, artemis_protocol_id). protocol_code / protocol_name
    -- excluded — SCD2 display per Bolton I6.
    md5(concat_ws('|',
        coalesce(to_char(week_start_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_protocol_id, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(chain_scope_hash, ''),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from scoped
