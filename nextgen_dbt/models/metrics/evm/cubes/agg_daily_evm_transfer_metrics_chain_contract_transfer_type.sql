-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Lifecycle parity with native_transfers_enabled_chains; remove macro once all chains validate. #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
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
      consumer_model='transfer_metrics_chain_contract_transfer_type',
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
    alias="daily_transfer_metrics_chain_contract_transfer_type",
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
    cluster_by=["block_date", "artemis_chain_id", "contract_address"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'transfer_metrics_chain_contract_transfer_type',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='transfer_metrics_chain_contract_transfer_type',
            target_fqn='METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type',
            processed_chains=only_run_chains
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_daily_metrics", false),
    on_schema_change="fail",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 1.1 of metrics-mart v1.
-- WIDE-CUBE design — emits paired `_observed` + `_filtered` columns per measure:
--   `_observed`     = full universe; mint/burn rows pass through to grain rows where labeled_transfer_type
--                column distinguishes them. No filters.
--   `_filtered`= legacy `_all` arm filter set via CASE-WHEN: amount_usd_legacy IS NOT NULL AND > 0.
--                Uses COALESCE-to-1 pricing (legacy waterfall_stablecoin_prices.sql:39 `else 1`).
-- This cube keeps labeled_transfer_type in grain, so consumers filter mint/burn at query time
-- (chain-grain cubes that COLLAPSE labeled_transfer_type bake the mint/burn filter into _filtered).

-- Phase 1 enrichment — legacy_all_filter macro emits `stablecoin_transfers_enriched` CTE
-- with `amount_usd_legacy = COALESCE(amount_usd, amount_native)`. No row-drop; row-drop moves
-- into the CASE-WHEN below.
{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=lookback_days,
    fully_backfill_chains=fully_backfill_chains,
    only_run_chains=only_run_chains,
    use_bridge=true,
    bridge_table_name='_sc_detected_contracts'
) }}

daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_symbol,
        labeled_transfer_type,

        -- amount_native is NUMBER on the labeled view; cast aggregates to FLOAT to match
        -- schema.yml data_type=float contract (FIXED vs REAL otherwise mismatches).
        --
        -- _observed flavor: full universe. NULL amount_usd propagates (nextgen-honest pricing-gap).
        sum(amount_usd)                                                                       as transfer_volume_usd_observed,
        sum(amount_native)::float                                                             as transfer_volume_native_observed,
        count(*)                                                                              as transfer_count_observed,
        count(distinct transaction_hash)                                                      as unique_transactions_observed,
        count(distinct from_address)                                                          as unique_senders_observed,
        count(distinct to_address)                                                            as unique_receivers_observed,

        -- _filtered flavor: legacy `_all` filter set baked in via CASE-WHEN.
        -- amount_usd_legacy > 0 mirrors legacy stablecoin_metrics_all.sql:16. At
        -- contract+transfer_type grain (this cube), labeled_transfer_type stays in grain;
        -- consumers filter mint/burn at query time. Volume + counts use the same filter.
        sum(case when amount_usd_legacy > 0 then amount_usd_legacy else 0 end)                as transfer_volume_usd_filtered,
        sum(case when amount_usd_legacy > 0 then amount_native    else 0 end)::float          as transfer_volume_native_filtered,
        count(case when amount_usd_legacy > 0 then 1 end)                                     as transfer_count_filtered,
        count(distinct case when amount_usd_legacy > 0 then transaction_hash end)             as unique_transactions_filtered,
        count(distinct case when amount_usd_legacy > 0 then from_address end)                 as unique_senders_filtered,
        count(distinct case when amount_usd_legacy > 0 then to_address end)                   as unique_receivers_filtered,

        -- Supply-impact metrics: rows already SELECTED by transfer_type predicates (mint/burn/release/deposit).
        -- _observed uses unfiltered amount_usd; _filtered uses amount_usd_legacy (no additional volume gate — the
        -- transfer_type predicate is itself the selection; legacy mint/burn aggregates pre-filter is
        -- redundant with this CASE).
        sum(case when is_supply_increase_mint then amount_usd else 0 end)                     as mint_volume_usd_observed,
        sum(case when is_supply_increase_mint then amount_native else 0 end)::float           as mint_volume_native_observed,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end)                     as burn_volume_usd_observed,
        sum(case when is_supply_decrease_burn then amount_native else 0 end)::float           as burn_volume_native_observed,
        sum(case when is_supply_increase_release then amount_usd else 0 end)                  as release_volume_usd_observed,
        sum(case when is_supply_increase_release then amount_native else 0 end)::float        as release_volume_native_observed,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end)                  as deposit_volume_usd_observed,
        sum(case when is_supply_decrease_deposit then amount_native else 0 end)::float        as deposit_volume_native_observed,

        sum(case when is_supply_increase_mint and amount_usd_legacy > 0 then amount_usd_legacy else 0 end)  as mint_volume_usd_filtered,
        sum(case when is_supply_increase_mint and amount_usd_legacy > 0 then amount_native    else 0 end)::float as mint_volume_native_filtered,
        sum(case when is_supply_decrease_burn and amount_usd_legacy > 0 then amount_usd_legacy else 0 end)  as burn_volume_usd_filtered,
        sum(case when is_supply_decrease_burn and amount_usd_legacy > 0 then amount_native    else 0 end)::float as burn_volume_native_filtered,
        sum(case when is_supply_increase_release and amount_usd_legacy > 0 then amount_usd_legacy else 0 end) as release_volume_usd_filtered,
        sum(case when is_supply_increase_release and amount_usd_legacy > 0 then amount_native    else 0 end)::float as release_volume_native_filtered,
        sum(case when is_supply_decrease_deposit and amount_usd_legacy > 0 then amount_usd_legacy else 0 end) as deposit_volume_usd_filtered,
        sum(case when is_supply_decrease_deposit and amount_usd_legacy > 0 then amount_native    else 0 end)::float as deposit_volume_native_filtered
    from stablecoin_transfers_enriched
    group by 1, 2, 3, 4, 5, 6
)

select
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    labeled_transfer_type,

    transfer_volume_usd_observed,
    transfer_volume_native_observed,
    transfer_count_observed,
    unique_transactions_observed,
    unique_senders_observed,
    unique_receivers_observed,
    mint_volume_usd_observed,
    mint_volume_native_observed,
    burn_volume_usd_observed,
    burn_volume_native_observed,
    release_volume_usd_observed,
    release_volume_native_observed,
    deposit_volume_usd_observed,
    deposit_volume_native_observed,

    transfer_volume_usd_filtered,
    transfer_volume_native_filtered,
    transfer_count_filtered,
    unique_transactions_filtered,
    unique_senders_filtered,
    unique_receivers_filtered,
    mint_volume_usd_filtered,
    mint_volume_native_filtered,
    burn_volume_usd_filtered,
    burn_volume_native_filtered,
    release_volume_usd_filtered,
    release_volume_native_filtered,
    deposit_volume_usd_filtered,
    deposit_volume_native_filtered,

    -- Hash-key tuple: (block_date, artemis_chain_id, contract_address, token_asset_class, labeled_transfer_type) per plan §1.1 + Bolton I6.
    -- token_symbol is a display column resolved from the current SCD2 dim row and is NOT in the hash — a symbol rename would otherwise double historical rows.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_volume_native_observed::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(unique_transactions_observed::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers_observed::varchar, '0'),
        coalesce(mint_volume_usd_observed::varchar, '0'),
        coalesce(mint_volume_native_observed::varchar, '0'),
        coalesce(burn_volume_usd_observed::varchar, '0'),
        coalesce(burn_volume_native_observed::varchar, '0'),
        coalesce(release_volume_usd_observed::varchar, '0'),
        coalesce(release_volume_native_observed::varchar, '0'),
        coalesce(deposit_volume_usd_observed::varchar, '0'),
        coalesce(deposit_volume_native_observed::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_volume_native_filtered::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_transactions_filtered::varchar, '0'),
        coalesce(unique_senders_filtered::varchar, '0'),
        coalesce(unique_receivers_filtered::varchar, '0'),
        coalesce(mint_volume_usd_filtered::varchar, '0'),
        coalesce(mint_volume_native_filtered::varchar, '0'),
        coalesce(burn_volume_usd_filtered::varchar, '0'),
        coalesce(burn_volume_native_filtered::varchar, '0'),
        coalesce(release_volume_usd_filtered::varchar, '0'),
        coalesce(release_volume_native_filtered::varchar, '0'),
        coalesce(deposit_volume_usd_filtered::varchar, '0'),
        coalesce(deposit_volume_native_filtered::varchar, '0')
    )) as value_hash,

    -- Freshness columns per plan §1.6 (populated via SELECT, not Snowflake column DEFAULT — dbt MERGE provides every column from staging).
    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
