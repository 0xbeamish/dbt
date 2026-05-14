-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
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

{# --- Phase 1.4 detection bridge: asset_class reclassification (supply cube) ---
   Inherits the bridge pattern from agg_daily_token_transfer_metrics (§1.4 / PR #3942).
   When gold_protocol_contracts classifies a contract as stablecoin after the last successful
   run (SCD2 effective_start_ts > synced_through_ts), the v1 cheat filter picks it up via the
   labeled view join, but the DELETE predicate on metric_hash can only reach rows inside the
   lookback window. The bridge temp table extends BOTH the CTE filter (widens staging) and
   the DELETE predicate (widens replacement scope) so historical dates for newly-in-scope
   contracts get surgically rewritten instead of duplicated.

   Macro selection per PR 1.3 lesson — supply cube grain includes contract_address, so
   build_stablecoin_contract_date_pred_filter applies cleanly: the bridge OR clause references
   dbt_internal_dest.contract_address. The grain-gap chain-only sibling (no contract column on
   target) drops bridge plumbing per §1.3; this cube keeps it because contract_address is a
   target column.

   consumer_model='token_supply' is a sibling watermark to 'token_transfer_metrics' /
   'token_address_metrics' / 'token_metrics_*' in CORE.REGISTRY.metadata_recency — each mart
   advances its own watermark on successful runs, so enabling detection for one doesn't force
   the others' backfill.

   Gated by enable_stablecoin_detection (default true as of #4195 — flipped after the
   #4196 bridge fix landed and Step 5 ETH operational reset rebuilt this cube; the
   token_supply consumer row is present in metadata_recency). #}
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_supply',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN SUPPLY'
  ) }}
{% endif %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{{ config(
    alias="daily_token_supply",
    enabled=true,
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_stablecoin_contract_date_pred_filter(
            lookback_days,
            '_sc_detected_contracts',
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
            'token_supply',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_supply", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics",
    tags=["metrics", "stablecoin", "supply", "phase2", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 2.2 of metrics-mart v1 per documentation/plans/2026-04-22-metrics-mart-v1.md §2.2.
-- Agnostic-family supply cube with v1 cheat filter scoping to stablecoins. Reads
-- vw_evm_address_balances_labeled directly (one row per (date, chain, contract, address)).
-- Phase 1.4 detection bridge layered on above — retroactively backfills contracts
-- newly-classified as stablecoin since the last successful run.
--
-- Source semantics: every balance row covers a single holder address on a single
-- (date, contract, chain). Aggregating to the (date, chain, contract, asset_class) grain
-- via SUM gives circulating supply (treasury + bridge addresses included to match legacy
-- stablecoin_supply convention; consumers excluding reserves filter on
-- `is_circulating_for_this_token = FALSE` at query time).
--
-- P2P semantics: filter to is_wallet=TRUE inside the SUM CASE so a single-pass aggregate
-- materializes both total and EOA-only supply at this grain.
--
-- token_symbol tie-break (claude[bot] correctness item #1, ratified pre-merge per
-- Chris's principle "enabled=false is not a license to defer correctness"):
-- token_symbol is EXCLUDED from the GROUP BY and resolved via MAX(token_symbol) tie-break.
-- Rationale: vw_evm_address_balances_labeled inherits token_symbol from
-- vw_coingecko_daily_token_observations_by_chain, where the same (date, chain, contract) can carry multiple
-- symbol values across SCD2 churn (CoinGecko symbol rename, late-arriving update). Including
-- token_symbol in the GROUP BY would produce two rows with identical metric_hash values
-- (the hash excludes token_symbol per Bolton I6 — display-only column) — duplicate keys on
-- delete+insert, unique-test failure on every churning incremental, downstream block.
-- Using MAX as the tie-break is deterministic and matches the §1.x convention of treating
-- token_symbol as a display column resolved from "the latest dim row at build time."
-- Closes Bolton's #4013 scoping for the supply cube — the warn-tracked drift is now safe
-- against duplicate-row collisions even when it surfaces.

with stablecoin_balances as (
    select *
    from {{ ref("vw_evm_address_balances_labeled") }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {% if is_incremental() and needs_model_build() -%}
        -- Bridge OR clause: pulls historical rows for contracts newly classified as stablecoin
        -- since last run. Guarded by is_incremental() and needs_model_build() so the bridge
        -- temp table is only referenced when the execute block above has created it. Bronze
        -- guarantees lowercase addresses on the labeled view.
        -- is_bridge_populated() gates emission for partition pruning (PR #4308 / #4370):
        -- empty-bridge runs (~99% of days) drop the OR-clause so Snowflake prunes by date.
        {% set bridge_has_rows = is_bridge_populated('_sc_detected_contracts') %}
        {% if bridge_has_rows %}
        or contract_address in (select contract_address from _sc_detected_contracts)
        {% endif %}
        {%- endif %}
        {%- if fully_backfill_chains|length > 0 %}
        -- Path A: fully_backfill_chains OR widening (synthesis §B1, Chris ratify msg 902).
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    )
      and token_asset_class = 'stablecoin'  -- v1 cheat filter; Phase 3+ expansion drops this via §1.4 detection bridge + §Expansion path
      {%- if only_run_chains|length > 0 %}
      -- Path A: only_run_chains AND-wrap outside the bridge OR-group.
      and {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
),

daily_supply as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_asset_class,
        max(token_symbol) as token_symbol,  -- tie-break across SCD2 token_symbol churn (see header)

        -- balance_native is FLOAT on the labeled view (raw / 10^decimals); cast SUM to FLOAT
        -- to match schema.yml data_type=float contract (FIXED vs REAL otherwise mismatches).
        sum(balance_usd) as supply_usd,
        sum(balance_native)::float as supply_native,
        sum(case when is_wallet then balance_usd else 0 end) as p2p_supply_usd,
        sum(case when is_wallet then balance_native else 0 end)::float as p2p_supply_native,

        -- Distinct-count discipline: holder counts are recomputed fresh at this grain
        -- against the per-address balance source — never SUM-from-aggregate (the §A5 trap
        -- from PR 1.10). At a single grain row, the labeled view contributes one row per
        -- holder address, so count(distinct address) is the natural definition.
        -- Filter `balance_native > 0` matches legacy `stablecoin_supply > 0` convention from
        -- macros/stablecoins/stablecoin_breakdown.sql (excludes zero-balance dust rows).
        count(distinct case when balance_native > 0 then address end) as holder_count,
        count(distinct case when is_wallet and balance_native > 0 then address end) as p2p_holder_count
    from stablecoin_balances
    group by 1, 2, 3, 4, 5
)

select
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    token_asset_class,

    supply_usd,
    supply_native,
    p2p_supply_usd,
    p2p_supply_native,
    holder_count,
    p2p_holder_count,

    -- Hash-key tuple: (block_date, artemis_chain_id, contract_address, token_asset_class) per plan §2.2 + Bolton I6.
    -- token_symbol is a display column resolved from the current SCD2 dim row and is NOT in the hash — a symbol rename would otherwise double historical rows.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(supply_usd::varchar, '0'),
        coalesce(supply_native::varchar, '0'),
        coalesce(p2p_supply_usd::varchar, '0'),
        coalesce(p2p_supply_native::varchar, '0'),
        coalesce(holder_count::varchar, '0'),
        coalesce(p2p_holder_count::varchar, '0')
    )) as value_hash,

    -- Freshness columns per plan §1.6 (populated via SELECT, not Snowflake column DEFAULT — dbt delete+insert provides every column from staging).
    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_supply
