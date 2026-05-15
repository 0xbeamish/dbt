-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Lifecycle parity with native_transfers_enabled_chains; remove macro once all chains validate. #}
{%- set only_run_chains = var('only_run_chains', []) -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{# --- Phase 1.4 detection bridge: OMITTED at chain-grain ---
   The §1.4 bridge widens the DELETE predicate via dbt_internal_dest.contract_address IN (...)
   so contracts newly classified as stablecoin can have their historical rows surgically
   re-replaced. Chain-grain cubes have NO contract_address in their target schema (the cube
   aggregates across all stablecoin contracts on a chain), so the bridge's DELETE pred would
   parse-fail at MERGE time. The bridge plumbing is therefore omitted entirely:

     - No execute-block run_stablecoin_detection() call.
     - No CTE bridge OR clause (`OR contract_address IN (SELECT ... FROM bridge)`).
     - No bridge-aware pred filter — uses bare build_chain_date_range_pred_filter.

   Reclassification semantics at chain-grain:
     - The 7-day lookback window catches recently-reclassified contracts via the standard
       CTE date filter (newly-stablecoin contracts active in the last 7 days fold into the
       chain aggregate naturally on the next incremental).
     - For older reclassifications (>7 days), chain-grain cubes require a full-refresh
       (allow_full_refresh_token_metrics_chain=true) — same operational stance as the
       Phase 3+ cheat-filter-removal rollout (see plan §"Expansion path").

   The post_hook update_metadata_recency is RETAINED (and the sibling watermark row in
   int_metadata_recency stays) for non-bridge run-health observability — operators tracking
   "when did this cube last successfully complete" still need the registry signal.

   Native-denominated metrics are intentionally OMITTED from this cube — at chain-only grain
   the SUM aggregates across multiple tokens (USDT + USDC + DAI + ...) and a single "native"
   value would mix denominations. Consumers needing native-denominated totals should query the
   chain+token-grain cube (agg_daily_evm_token_metrics_chain_token) and post-aggregate per-token. #}

{{ config(
    alias="daily_evm_token_metrics_chain",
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
            end_date=backfill_end_date
        )
    ],
    cluster_by=["block_date", "artemis_chain_id"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'token_metrics_chain',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_metrics_chain',
            target_fqn='CORE.METRICS.daily_token_metrics_chain',
            processed_chains=only_run_chains,
            target_has_contract_address=false
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_metrics_chain", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 1.3 of metrics-mart v1 per documentation/plans/2026-04-22-metrics-mart-v1.md §1.3.
-- Chain-grain stablecoin cube — chain-level totals per asset class. unique_senders is fresh
-- at this grain (chain-level stablecoin DAU across all in-scope contracts on that chain).
-- v1 stablecoin scope; ~30 rows/day, expands post-cheat-filter-drop.

with stablecoin_transfers as (
    select *
    from {{ ref("vw_evm_token_transfers_labeled") }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        -- Path A: fully_backfill_chains OR widening (synthesis §B1, Chris ratify msg 902).
        -- Chain-grain cube — no bridge OR-clause, but the same widening pattern keeps the
        -- vars symmetric with the predicate side and the labeled-view-direct cubes.
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    )
      and token_asset_class = 'stablecoin'
      {%- if only_run_chains|length > 0 %}
      -- Path A: only_run_chains AND-wrap restricts staging to the named chains.
      and {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
),

daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        token_asset_class,

        sum(amount_usd) as transfer_volume_usd,
        count(*) as transfer_count,
        count(distinct transaction_hash) as unique_transactions,
        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers,

        sum(case when is_supply_increase_mint then amount_usd else 0 end) as mint_volume_usd,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end) as burn_volume_usd,
        sum(case when is_supply_increase_release then amount_usd else 0 end) as release_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end) as deposit_volume_usd
    from stablecoin_transfers
    group by 1, 2, 3, 4
)

select
    block_date,
    artemis_chain_id,
    chain,
    token_asset_class,

    transfer_volume_usd,
    transfer_count,
    unique_transactions,
    unique_senders,
    unique_receivers,
    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd::varchar, '0'),
        coalesce(transfer_count::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
