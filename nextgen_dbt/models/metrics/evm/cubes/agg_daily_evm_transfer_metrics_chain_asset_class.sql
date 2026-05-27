-- metric_hash_version: v1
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
    alias="daily_transfer_metrics_chain_asset_class",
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
            'transfer_metrics_chain_asset_class',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='transfer_metrics_chain_asset_class',
            target_fqn='METRICS.EVM.daily_transfer_metrics_chain_asset_class',
            processed_chains=only_run_chains,
            target_has_contract_address=false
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

-- Phase 1.3 of metrics-mart v1.
-- WIDE-CUBE design — emits paired `_observed` + `_filtered` columns per measure.
-- Chain-grain (labeled_transfer_type COLLAPSED in GROUP BY) — so the `_filtered` filter MUST
-- bake in the mint/burn exclusion (legacy `agg_chain_stablecoin_transfers.sql:423-425` zeros
-- mint/burn `transfer_volume` upstream; legacy `_all` then drops via `> 0`. Nextgen labeled
-- view doesn't zero, so explicit `labeled_transfer_type NOT IN ('mint','burn')` is required
-- at chain-grain to match legacy parity).
--
-- DAU (`unique_senders`) `_filtered` semantic: STRICT-A — exclude mint/burn rows entirely
-- from the DISTINCT count (matches legacy parity exactly). Minters and burners ARE active
-- addresses; legacy convention treats them as mechanical flow rather than user activity.
-- We adopt the legacy convention for cutover parity; future revisions may reconsider the
-- semantic. Same `labeled_transfer_type NOT IN ('mint','burn')` filter as the chain-grain
-- volume metrics — uniform `_filtered` shape.

-- Phase 1 enrichment via legacy_all_filter — chain-grain cube has no contract_address in
-- target grain, so the §1.4 detection bridge can't be applied at the DELETE pred (would
-- parse-fail at MERGE time). use_bridge=false skips the bridge OR-clause entirely.
{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=lookback_days,
    fully_backfill_chains=fully_backfill_chains,
    only_run_chains=only_run_chains,
    use_bridge=false
) }}

daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        token_asset_class,

        -- _observed flavor: full universe (mint/burn rows INCLUDED).
        sum(amount_usd)                                                                       as transfer_volume_usd_observed,
        count(*)                                                                              as transfer_count_observed,
        count(distinct transaction_hash)                                                      as unique_transactions_observed,
        count(distinct from_address)                                                          as unique_senders_observed,
        count(distinct to_address)                                                            as unique_receivers_observed,

        sum(case when is_supply_increase_mint then amount_usd else 0 end)                     as mint_volume_usd_observed,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end)                     as burn_volume_usd_observed,
        sum(case when is_supply_increase_release then amount_usd else 0 end)                  as release_volume_usd_observed,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end)                  as deposit_volume_usd_observed,

        -- _filtered flavor: legacy `_all` filter set + mint/burn exclusion (chain-grain
        -- requirement — see header comment).
        sum(case when amount_usd_legacy > 0
                  and labeled_transfer_type not in ('mint','burn')
                  then amount_usd_legacy else 0 end)                                          as transfer_volume_usd_filtered,
        count(case when amount_usd_legacy > 0
                    and labeled_transfer_type not in ('mint','burn')
                    then 1 end)                                                               as transfer_count_filtered,
        count(distinct case when amount_usd_legacy > 0
                              and labeled_transfer_type not in ('mint','burn')
                              then transaction_hash end)                                      as unique_transactions_filtered,

        -- DAU + receivers `_filtered`: STRICT-A — exclude mint/burn rows from DISTINCT
        -- counts (legacy parity). Burn-side EOAs and mint-origin both drop together.
        count(distinct case when amount_usd_legacy > 0
                              and labeled_transfer_type not in ('mint','burn')
                              then from_address end)                                          as unique_senders_filtered,
        count(distinct case when amount_usd_legacy > 0
                              and labeled_transfer_type not in ('mint','burn')
                              then to_address end)                                            as unique_receivers_filtered,

        -- Supply-impact metrics use amount_usd_legacy (COALESCE-to-1) + the transfer_type
        -- predicate already selects exactly the mint/burn/release/deposit rows.
        sum(case when is_supply_increase_mint and amount_usd_legacy > 0 then amount_usd_legacy else 0 end)    as mint_volume_usd_filtered,
        sum(case when is_supply_decrease_burn and amount_usd_legacy > 0 then amount_usd_legacy else 0 end)    as burn_volume_usd_filtered,
        sum(case when is_supply_increase_release and amount_usd_legacy > 0 then amount_usd_legacy else 0 end) as release_volume_usd_filtered,
        sum(case when is_supply_decrease_deposit and amount_usd_legacy > 0 then amount_usd_legacy else 0 end) as deposit_volume_usd_filtered
    from stablecoin_transfers_enriched
    group by 1, 2, 3, 4
)

select
    block_date,
    artemis_chain_id,
    chain,
    token_asset_class,

    transfer_volume_usd_observed,
    transfer_count_observed,
    unique_transactions_observed,
    unique_senders_observed,
    unique_receivers_observed,
    mint_volume_usd_observed,
    burn_volume_usd_observed,
    release_volume_usd_observed,
    deposit_volume_usd_observed,

    transfer_volume_usd_filtered,
    transfer_count_filtered,
    unique_transactions_filtered,
    unique_senders_filtered,
    unique_receivers_filtered,
    mint_volume_usd_filtered,
    burn_volume_usd_filtered,
    release_volume_usd_filtered,
    deposit_volume_usd_filtered,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(unique_transactions_observed::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers_observed::varchar, '0'),
        coalesce(mint_volume_usd_observed::varchar, '0'),
        coalesce(burn_volume_usd_observed::varchar, '0'),
        coalesce(release_volume_usd_observed::varchar, '0'),
        coalesce(deposit_volume_usd_observed::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_transactions_filtered::varchar, '0'),
        coalesce(unique_senders_filtered::varchar, '0'),
        coalesce(unique_receivers_filtered::varchar, '0'),
        coalesce(mint_volume_usd_filtered::varchar, '0'),
        coalesce(burn_volume_usd_filtered::varchar, '0'),
        coalesce(release_volume_usd_filtered::varchar, '0'),
        coalesce(deposit_volume_usd_filtered::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
