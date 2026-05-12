-- metric_hash_version: v2  (bumped from v1 — value semantics shift due to legacy methodology port)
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

{# --- Parity sibling of agg_daily_token_metrics_chain_token (C-priced + legacy methodology) ---
   Per the redesign in ~/farm-artemis-data/peter/planning/2026-05-04-parity-cube-c-redesign.md
   (Chris ratify msgs 1840-1869). Same Phase 1+2 source CTE chain as the transfer/address
   parity siblings (read C-priced labeled view + COALESCE-to-1 + NULL/zero filter +
   self-transfer filter + intra-CEX/intra-MM exclusion); differs in Phase 3 — collapses
   labeled_transfer_type out of grain (chain+token grain only, per production sibling).

   Path C (per ratify §6.8): legacy semantic encoded INLINE; no apply_legacy_X() macros.
   See parity_agg_daily_token_transfer_metrics.sql for the full source-of-truth references. #}

{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_metrics_chain_token_parity',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN METRICS CHAIN_TOKEN PARITY (C + legacy methodology)'
  ) }}
{% endif %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{{ config(
    alias="parity_daily_token_metrics_chain_token",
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
            'token_metrics_chain_token_parity',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_metrics_chain_token_parity',
            target_fqn='CORE.METRICS.parity_daily_token_metrics_chain_token',
            processed_chains=only_run_chains
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_metrics_chain_token_parity", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics",
    tags=["metrics", "stablecoin", "phase1", "parity", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- ===========================================================================
-- Phase 1 — read labeled view (C-priced) + COALESCE-to-1 for missing prices
-- ===========================================================================
-- Mirrors waterfall_stablecoin_prices.sql:39 `else 1` baseline. See
-- parity_agg_daily_token_transfer_metrics.sql Phase 1 comment for the full rationale.
with stablecoin_transfers_priced as (
    select
        ttl.* exclude (amount_usd),
        coalesce(ttl.amount_usd, ttl.amount_native) as amount_usd_legacy
    from {{ ref("vw_evm_token_transfers_labeled") }} ttl
    where (
        {{ build_date_cte_filter(date_column='ttl.block_date', lookback_days=lookback_days) }}
        {% if is_incremental() and needs_model_build() -%}
        {% set bridge_has_rows = is_bridge_populated('_sc_detected_contracts') %}
        {% if bridge_has_rows %}
        or ttl.contract_address in (select contract_address from _sc_detected_contracts)
        {% endif %}
        {%- endif %}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains, table_alias='ttl') }}
        {%- endif %}
    )
      and ttl.token_asset_class = 'stablecoin'
      {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains, table_alias='ttl') }}
      {%- endif %}
),

-- ===========================================================================
-- Phase 2a — NULL/zero amount filter + self-transfer filter (universe-wide)
-- ===========================================================================
-- Mirrors p2p_stablecoin_transfers.sql:18 + :111. Per ratify §6.4 — self-transfer applied
-- to all branches.
stablecoin_transfers_filtered as (
    select *
    from stablecoin_transfers_priced
    where amount_usd_legacy is not null
      and amount_usd_legacy > 0
      and from_address != to_address
),

-- ===========================================================================
-- Phase 2b — intra-CEX/intra-MM exclusion (same-app pairs only)
-- ===========================================================================
-- Mirrors legacy intra_cex_tx_filter; same-app pairs only per ratify §6.2.
stablecoin_transfers_clean as (
    select *
    from stablecoin_transfers_filtered
    where not (
        coalesce(from_sub_category_id, '') in ('cex', 'market_maker')
        and coalesce(to_sub_category_id, '') in ('cex', 'market_maker')
        and from_application_id = to_application_id
        and from_application_id is not null
    )
),

-- ===========================================================================
-- Phase 3 — aggregate at production chain+token grain (collapses labeled_transfer_type)
-- ===========================================================================
-- Drops labeled_transfer_type from grain (per production agg_daily_token_metrics_chain_token).
-- unique_senders is now correctly per-(date, chain, contract) without cross-transfer-type
-- double-counting (Bolton I6 rationale carried forward from production cube).
daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_symbol,
        token_asset_class,

        sum(amount_usd_legacy) as transfer_volume_usd,
        sum(amount_native)::float as transfer_volume_native,
        count(*) as transfer_count,
        count(distinct transaction_hash) as unique_transactions,
        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers,

        sum(case when is_supply_increase_mint then amount_usd_legacy else 0 end) as mint_volume_usd,
        sum(case when is_supply_increase_mint then amount_native else 0 end)::float as mint_volume_native,
        sum(case when is_supply_decrease_burn then amount_usd_legacy else 0 end) as burn_volume_usd,
        sum(case when is_supply_decrease_burn then amount_native else 0 end)::float as burn_volume_native,
        sum(case when is_supply_increase_release then amount_usd_legacy else 0 end) as release_volume_usd,
        sum(case when is_supply_increase_release then amount_native else 0 end)::float as release_volume_native,
        sum(case when is_supply_decrease_deposit then amount_usd_legacy else 0 end) as deposit_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_native else 0 end)::float as deposit_volume_native
    from stablecoin_transfers_clean
    group by 1, 2, 3, 4, 5, 6
)

select
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    token_asset_class,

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

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, '')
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

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
