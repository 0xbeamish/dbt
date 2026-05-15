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

{# --- Phase 1.4 detection bridge: asset_class reclassification ---
   When gold_protocol_contracts classifies a contract as stablecoin after the last
   successful run (SCD2 effective_start_ts > synced_through_ts), the v1 cheat filter
   (WHERE token_asset_class='stablecoin') picks it up via the labeled view join, but the
   DELETE predicate on metric_hash can only reach rows inside the lookback window. The bridge
   temp table extends BOTH the CTE filter (widens staging) and the DELETE predicate (widens
   replacement scope) so historical dates for newly-in-scope contracts get surgically rewritten
   instead of duplicated.

   Plan §1.4 + reference pattern: nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql
   Phase 1b (execute-block in model body BEFORE {{ config() }}, needs_model_build() gate,
   session temp table single-source-of-truth, post-hook watermark update).

   run_stablecoin_detection is vm-agnostic — its detection queries read
   gold_protocol_contracts with asset_class='stablecoin' AND is_current=TRUE, which spans
   all VMs under one canonical dim.

   Gated by enable_stablecoin_detection (default true as of #4195 — flipped after the
   #4196 bridge fix landed and Step 5 ETH operational reset rebuilt this cube; the
   token_transfer_metrics consumer row is present in metadata_recency). #}
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_transfer_metrics',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN TRANSFER METRICS'
  ) }}
{% endif %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{# --- Full-refresh warehouse: NEXTGEN_EVM_4XL (canonical for the cube family) ---
   Empirical sizing from the 2026-04-28 prod full-refresh (Chris ratify msg 1053):
   the all-chains all-time CTAS over `vw_evm_token_transfers_labeled` filtered to
   stablecoin universe spilled 6.91 TB to local storage on 2XL. 2XL ships with
   ~256 GB RAM; the join state exceeded that and Snowflake spilled to remote
   storage, ballooning wall-clock. 4XL has ~512 GB RAM, fits the working set.

   Canonical for all 22 cubes in this directory — see the bump PR for the full
   sizing rationale. Daily incremental scans stay on NEXTGEN_EVM_LARGE (first
   prehook arg); only --full-refresh paths get the 4XL bump. #}
{{ config(
    alias="daily_evm_token_transfer_metrics",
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
    cluster_by=["block_date", "artemis_chain_id", "token_asset_class"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'token_transfer_metrics',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_transfer_metrics',
            target_fqn='CORE.METRICS.daily_token_transfer_metrics',
            processed_chains=only_run_chains
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_transfer_metrics", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 1.1 of metrics-mart v1 per documentation/plans/2026-04-22-metrics-mart-v1.md §1.1.
-- Agnostic-family transfer-metrics cube with v1 cheat filter scoping to stablecoins.
-- Phase 1.4 detection bridge layered on above — retroactively backfills contracts
-- newly-classified as stablecoin since the last successful run.

with stablecoin_transfers as (
    select *
    from {{ ref("vw_evm_token_transfers_labeled") }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {% if is_incremental() and needs_model_build() -%}
        -- Bridge OR clause: pulls historical rows for contracts newly classified as stablecoin
        -- since last run. Guarded by is_incremental() and needs_model_build() so the bridge
        -- temp table is only referenced when the execute block above has created it. Bronze
        -- guarantees lowercase addresses on the labeled view; bridge addresses are lowercased
        -- on insert (create_stablecoin_detection_bridge) so a bare IN match is sufficient.
        -- is_bridge_populated() gates emission for partition pruning (PR #4308 / #4370):
        -- empty-bridge runs (~99% of days) drop the OR-clause so Snowflake prunes by date.
        {% set bridge_has_rows = is_bridge_populated('_sc_detected_contracts') %}
        {% if bridge_has_rows %}
        or contract_address in (select contract_address from _sc_detected_contracts)
        {% endif %}
        {%- endif %}
        {%- if fully_backfill_chains|length > 0 %}
        -- Path A: fully_backfill_chains OR widens staging to full history for the named
        -- chains, mirroring the build_chain_date_pred_filter Mode A widening on the DELETE
        -- side. Symmetric with core/evm. (Chris ratify msg 902 / synthesis §B1.)
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    )
      and token_asset_class = 'stablecoin'  -- v1 cheat filter; Phase 3+ expansion drops this via §1.4 detection bridge + §Expansion path
      {%- if only_run_chains|length > 0 %}
      -- Path A: only_run_chains AND-wrap is OUTSIDE the bridge OR-group so it scopes both
      -- the lookback window AND the bridge-detected contracts to the named chains. Composing
      -- inside the OR-group would let bridge contracts leak across chains via SQL precedence
      -- (AND-before-OR). Synthesis §D1 / §B1.
      and {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
),

daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        -- amount_native is NUMBER on the labeled view; cast aggregates to FLOAT to match
        -- schema.yml data_type=float contract (FIXED vs REAL otherwise mismatches).
        sum(amount_usd) as transfer_volume_usd,
        sum(amount_native)::float as transfer_volume_native,
        count(*) as transfer_count,
        count(distinct transaction_hash) as unique_transactions,
        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers,

        sum(case when is_supply_increase_mint then amount_usd else 0 end) as mint_volume_usd,
        sum(case when is_supply_increase_mint then amount_native else 0 end)::float as mint_volume_native,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end) as burn_volume_usd,
        sum(case when is_supply_decrease_burn then amount_native else 0 end)::float as burn_volume_native,
        sum(case when is_supply_increase_release then amount_usd else 0 end) as release_volume_usd,
        sum(case when is_supply_increase_release then amount_native else 0 end)::float as release_volume_native,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end) as deposit_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_native else 0 end)::float as deposit_volume_native
    from stablecoin_transfers
    group by 1, 2, 3, 4, 5, 6, 7
)

select
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    token_asset_class,
    labeled_transfer_type,

    transfer_volume_usd,
    transfer_volume_native,
    transfer_count,
    unique_transactions,
    unique_senders,
    unique_receivers,
    mint_volume_usd,
    mint_volume_native,
    burn_volume_usd,
    burn_volume_native,
    release_volume_usd,
    release_volume_native,
    deposit_volume_usd,
    deposit_volume_native,

    -- Hash-key tuple: (block_date, artemis_chain_id, contract_address, token_asset_class, labeled_transfer_type) per plan §1.1 + Bolton I6.
    -- token_symbol is a display column resolved from the current SCD2 dim row and is NOT in the hash — a symbol rename would otherwise double historical rows.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd::varchar, '0'),
        coalesce(transfer_volume_native::varchar, '0'),
        coalesce(transfer_count::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(mint_volume_native::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(burn_volume_native::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(release_volume_native::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0'),
        coalesce(deposit_volume_native::varchar, '0')
    )) as value_hash,

    -- Freshness columns per plan §1.6 (populated via SELECT, not Snowflake column DEFAULT — dbt MERGE provides every column from staging).
    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
