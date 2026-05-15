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

{# --- Parity sibling of agg_daily_evm_token_transfer_metrics (C-priced + legacy `_all` methodology) ---
   Per the redesign in ~/farm-artemis-data/peter/planning/2026-05-04-parity-cube-c-redesign.md
   (Chris ratify msgs 1840/1842/1844/1846/1848/1850/1859/1861/1863/1865/1867/1869): parity
   cubes read C (canonical pricing, same vw_evm_token_transfers_labeled as production) and
   apply legacy CALCULATION METHODOLOGY inline. Compared in tests against legacy
   fact_<chain>_stablecoin_metrics_* directly. Production cubes stay nextgen-correct
   ("raw flow" semantics; no legacy filters baked in).

   Legacy semantic application — `legacy_all_filter` (2026-05-13, #4515):
   the cube applies `legacy_all_filter` (minimal — `amount_usd_legacy > 0` only, mirrors
   stablecoin_metrics_all.sql:16) rather than the previous universal filter chain. This
   keeps `_all` branch comparisons faithful to legacy `_all` semantic, which empirically
   includes self-transfer + intra-CEX/MM rows in its SUM. The PRIOR macro
   `apply_legacy_methodology_filters` applied the strict p2p filter chain UNIVERSALLY,
   dropping rows that legacy `_all` keeps (Joanna 2026-05-13 decomp: USDC ~7.7% / USDT
   ~14.0% mean drift; intra-CEX/MM was the entire driver).

   Branch-specific application at consumer layer:
   - The comparison view `vw_comparison_stablecoin_transfer_volume_all` aggregates rows
     where `labeled_transfer_type NOT IN ('mint', 'burn')` — matches legacy `_all` universe.
   - `vw_comparison_stablecoin_transfer_volume_p2p` aggregates `labeled_transfer_type = 'p2p'`
     rows — naturally excludes mint/burn/cex_internal via the labeling taxonomy. Tiny
     residual drift (~0.05% self-transfer rows labeled 'p2p') accepted per Joanna's empirical
     decomp; legacy strict p2p semantic available via `legacy_p2p_filter` macro for future
     consumers.

   Encoded legacy semantics (with source-of-truth references):
   - COALESCE-to-1 for missing stablecoin prices  (mirrors waterfall_stablecoin_prices.sql:39)
   - NULL/zero amount_usd filter                  (mirrors stablecoin_metrics_all.sql:16)

   Same alias as #4249's predecessor (parity_daily_token_transfer_metrics) to preserve
   Snowflake table identity. metric_hash_version bumps to v2 because value semantics shift
   (B-priced → C-priced + legacy filters). Detection bridge `_sc_detected_contracts` is
   shared with the production family; watermark `token_transfer_metrics_parity` is independent.
#}

{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_transfer_metrics_parity',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN TRANSFER METRICS PARITY (C + legacy methodology)'
  ) }}
{% endif %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{{ config(
    alias="parity_daily_evm_token_transfer_metrics",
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
            'token_transfer_metrics_parity',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_transfer_metrics_parity',
            target_fqn='CORE.METRICS.parity_daily_token_transfer_metrics',
            processed_chains=only_run_chains
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_transfer_metrics_parity", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics_evm_parity",
    tags=["metrics", "stablecoin", "phase1", "parity", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=lookback_days,
    fully_backfill_chains=fully_backfill_chains,
    only_run_chains=only_run_chains,
    bridge_table_name='_sc_detected_contracts'
) }}

-- ===========================================================================
-- Phase 3 — aggregate at production cube grain (mirrors agg_daily_evm_token_transfer_metrics)
-- ===========================================================================
-- labeled_transfer_type is preserved in grain so the parity test macro can apply
-- branch-specific filters at query time (matches existing test pattern). Sum-additive
-- metrics aggregate across labeled_transfer_type rows; unique_senders/receivers are
-- NOT sum-additive — the parity test macro reads from vw_evm_token_transfers_labeled
-- separately for distinct counts at the legacy chain+contract+date grain.
daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        -- Parity supply/transfer zeroing — mirrors legacy
        -- macros/stablecoins/agg_chain_stablecoin_transfers.sql:379-425 (mint/burn
        -- zeroing via is_mint/is_burn) + stablecoin_metrics_automatic_labels.sql:12-39
        -- (supply zeroing via premint/bridge address membership). Rows where either
        -- side is a treasury/bridge/pegkeeper/premint address contribute 0 to
        -- transfer_volume — matches legacy `transfer_volume = 0 when mint/burn`.
        -- Per Fork C5 + Fork F (decisions_log.md 2026-05-14). See
        -- nextgen_dbt/documentation/metrics/rollout_playbook.md §F.
        sum(case when is_from_address_circulating and is_to_address_circulating then amount_usd_legacy else 0 end) as transfer_volume_usd,
        sum(case when is_from_address_circulating and is_to_address_circulating then amount_native else 0 end)::float as transfer_volume_native,
        sum(case when is_from_address_circulating and is_to_address_circulating then 1 else 0 end) as transfer_count,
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

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
