-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=49) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# --- Phase 1.9 weekly rollup of agg_daily_evm_transfer_metrics_chain_contract_transfer_type (§1.1 sibling) ---
   Additive metrics SUM from the daily sibling cube; distinct-count metrics
   (unique_senders / unique_receivers) recompute fresh against
   vw_evm_token_transfers_labeled at the rollup grain per §A5 ratification
   (2026-04-23 11:17 UTC) — DIRECT read from the labeled view, NOT derivation
   from the address mart. Avoids the sum-of-distinct-counts double-count that
   averaging across days would produce.

   §1.4 detection bridge OMITTED — rollup cubes accept the operational stance
   that older asset_class reclassifications (>49-day window) require a
   --full-refresh, same posture as PR 1.3 chain-grain cubes. The 7-week
   incremental lookback naturally absorbs any reclassification within window.

   Native-denominated metrics RETAINED — this cube has contract_address in
   the grain so a single "native" denomination per row is meaningful (one
   token per row). Chain-grain rollups omit native columns; symbol-grain
   rollups retain them.

   See documentation/plans/2026-04-22-metrics-mart-v1.md §1.9 for the full spec
   and §A5 for the DIRECT-from-labeled-view rationale. #}

{{ config(
    alias="weekly_transfer_metrics_chain_contract_transfer_type",
    enabled=false,
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_range_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            date_column='week_start_date'
        )
    ],
    cluster_by=["week_start_date", "artemis_chain_id", "token_asset_class"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'weekly_transfer_metrics_chain_contract_transfer_type',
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
    tags=["metrics", "stablecoin", "weekly", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- depends_on: {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
-- depends_on: {{ ref('vw_evm_token_transfers_labeled') }}

with additive as (
    select
        date_trunc('week', block_date)::date as week_start_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        sum(transfer_volume_usd_observed) as transfer_volume_usd,
        sum(transfer_volume_native_observed)::float as transfer_volume_native,
        sum(transfer_count_observed) as transfer_count,
        sum(unique_transactions_observed) as unique_transactions,

        sum(mint_volume_usd_observed) as mint_volume_usd,
        sum(mint_volume_native_observed)::float as mint_volume_native,
        sum(burn_volume_usd_observed) as burn_volume_usd,
        sum(burn_volume_native_observed)::float as burn_volume_native,
        sum(release_volume_usd_observed) as release_volume_usd,
        sum(release_volume_native_observed)::float as release_volume_native,
        sum(deposit_volume_usd_observed) as deposit_volume_usd,
        sum(deposit_volume_native_observed)::float as deposit_volume_native,

        -- Max underlying block_date contributing to this rollup row (computed
        -- in-line with the GROUP BY rather than via correlated subquery per
        -- §1.9 template). Drives the freshness contract: a partial-week row's
        -- data_through_date is the latest day available, not the Monday start.
        max(block_date) as data_through_date
    from {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        -- Path A: fully_backfill_chains OR widening (synthesis §B1, Chris ratify msg 902).
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    )
    {%- if only_run_chains|length > 0 %}
    -- Path A: only_run_chains AND-wrap restricts staging to the named chains.
    and {{ build_chain_in_clause(only_run_chains) }}
    {%- endif %}
    group by 1, 2, 3, 4, 5, 6, 7
),

fresh_dau as (
    -- DIRECT from labeled view per §A5 ratified 2026-04-23 11:17 UTC.
    -- Distinct-counts must be recomputed at the rollup grain — a daily-sibling
    -- SUM(unique_senders) double-counts wallets active on multiple days.
    select
        date_trunc('week', block_date)::date as week_start_date,
        artemis_chain_id,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers
    from {{ ref('vw_evm_token_transfers_labeled') }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        -- Path A: fully_backfill_chains OR widening (synthesis §B1, Chris ratify msg 902).
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    )
      and token_asset_class = 'stablecoin'
      {%- if only_run_chains|length > 0 %}
      -- Path A: only_run_chains AND-wrap restricts staging to the named chains.
      and {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
    group by 1, 2, 3, 4, 5, 6
),

joined as (
    select
        a.week_start_date,
        a.artemis_chain_id,
        a.chain,
        a.contract_address,
        a.token_symbol,
        a.token_asset_class,
        a.labeled_transfer_type,

        a.transfer_volume_usd,
        a.transfer_volume_native,
        a.transfer_count,
        a.unique_transactions,
        f.unique_senders,
        f.unique_receivers,
        a.mint_volume_usd,
        a.mint_volume_native,
        a.burn_volume_usd,
        a.burn_volume_native,
        a.release_volume_usd,
        a.release_volume_native,
        a.deposit_volume_usd,
        a.deposit_volume_native,
        a.data_through_date
    from additive a
    left join fresh_dau f
        on a.week_start_date = f.week_start_date
       and a.artemis_chain_id = f.artemis_chain_id
       and a.contract_address = f.contract_address
       and a.token_symbol = f.token_symbol
       and a.token_asset_class = f.token_asset_class
       and a.labeled_transfer_type = f.labeled_transfer_type
)

select
    week_start_date,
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
        coalesce(to_char(week_start_date, 'YYYY-MM-DD'), ''),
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
    data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from joined
