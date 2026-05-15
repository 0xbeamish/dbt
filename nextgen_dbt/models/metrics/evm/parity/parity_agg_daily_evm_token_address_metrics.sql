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

{# --- Parity sibling of agg_daily_evm_token_address_metrics (C-priced + legacy methodology) ---
   Per the redesign in ~/farm-artemis-data/peter/planning/2026-05-04-parity-cube-c-redesign.md
   (Chris ratify msgs 1840-1869). Same Phase 1+2 source CTE chain as parity_agg_daily_evm_token_transfer_metrics
   (read C-priced labeled view + COALESCE-to-1 + NULL/zero filter + self-transfer filter +
   intra-CEX/intra-MM exclusion); differs only in Phase 3 — adds from_address to grain
   (mirrors production address_metrics cube grain).

   Path C (per ratify §6.8): legacy semantic encoded INLINE; no apply_legacy_X() macros.
   See parity_agg_daily_evm_token_transfer_metrics.sql for the full source-of-truth references. #}

{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_address_metrics_parity',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN ADDRESS METRICS PARITY (C + legacy methodology)'
  ) }}
{% endif %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{{ config(
    alias="parity_daily_evm_token_address_metrics",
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
    cluster_by=["block_date", "artemis_chain_id", "from_address"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'token_address_metrics_parity',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_address_metrics_parity',
            target_fqn='CORE.METRICS.parity_daily_token_address_metrics',
            processed_chains=only_run_chains
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_address_metrics_parity", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics_evm_parity",
    tags=["metrics", "stablecoin", "address_grain", "phase1", "parity", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

{# Legacy `_all` filter chain — Phase 1 (priced) + Phase 2 (NULL/zero amount only).
   Mirrors stablecoin_metrics_all.sql:16 verbatim. Replaces the previous inline 3-phase
   chain (NULL/zero + self-transfer + intra-CEX/MM) which over-filtered vs legacy `_all`
   semantic (Joanna 2026-05-13 decomp; #4515). The strict p2p filter chain is preserved
   in `legacy_p2p_filter` macro for callers that need strict legacy `_p2p` semantic. #}
{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=lookback_days,
    fully_backfill_chains=fully_backfill_chains,
    only_run_chains=only_run_chains,
    bridge_table_name='_sc_detected_contracts'
) }}

-- ===========================================================================
-- Phase 3 — aggregate at production address-grain (mirrors agg_daily_evm_token_address_metrics)
-- ===========================================================================
-- from_address added to grain; unique_recipients tracked (no unique_senders since each row
-- IS a sender). Per the legacy `(date, from_address, contract_address)` grain on the
-- fact_<chain>_stablecoin_metrics_* family.
daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        from_address,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        -- Parity zeroing per legacy mint/burn + premint/bridge semantic — see
        -- nextgen_dbt/documentation/metrics/rollout_playbook.md §F.
        sum(case when is_from_address_circulating and is_to_address_circulating then amount_usd_legacy else 0 end) as transfer_volume_usd,
        sum(case when is_from_address_circulating and is_to_address_circulating then amount_native else 0 end)::float as transfer_volume_native,
        sum(case when is_from_address_circulating and is_to_address_circulating then 1 else 0 end) as transfer_count,
        count(distinct to_address) as unique_recipients
    from stablecoin_transfers_clean
    group by 1, 2, 3, 4, 5, 6, 7, 8
)

select
    block_date,
    artemis_chain_id,
    chain,
    from_address,
    contract_address,
    token_symbol,
    token_asset_class,
    labeled_transfer_type,

    transfer_volume_usd,
    transfer_volume_native,
    transfer_count,
    unique_recipients,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(from_address), ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd::varchar, '0'),
        coalesce(transfer_volume_native::varchar, '0'),
        coalesce(transfer_count::varchar, '0'),
        coalesce(unique_recipients::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
