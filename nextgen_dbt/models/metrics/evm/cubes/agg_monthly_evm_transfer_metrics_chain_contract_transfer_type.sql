-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=92) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# --- Phase 1.9 monthly rollup of agg_daily_evm_transfer_metrics_chain_contract_transfer_type (§1.1 sibling) ---
   Same shape as the weekly sibling (agg_weekly_evm_token_transfer_metrics) — additive metrics
   SUM from the daily cube, distinct-counts recompute fresh on the labeled view at the
   month-truncated grain per §A5 ratification (2026-04-23 11:17 UTC) — DIRECT read.

   3-month (92-day) incremental lookback per §1.9 spec; longer than the weekly 49-day
   window because month boundaries align less frequently with sysdate.

   §1.4 detection bridge OMITTED (rollup cubes accept --full-refresh stance for older
   asset_class reclassifications). Native-denominated metrics RETAINED — single
   contract_address per row keeps "native" denomination unambiguous. #}

{{ config(
    alias="monthly_transfer_metrics_chain_contract_transfer_type",
    enabled=false,
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_range_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            date_column='month_start_date'
        )
    ],
    cluster_by=["month_start_date", "artemis_chain_id", "token_asset_class"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'monthly_transfer_metrics_chain_contract_transfer_type',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection',
            cadence='monthly'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_monthly_metrics", false),
    on_schema_change="fail",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "monthly", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- depends_on: {{ ref('agg_daily_evm_transfer_metrics_chain_contract_transfer_type') }}
-- depends_on: {{ ref('vw_evm_token_transfers_labeled') }}

with additive as (
    select
        date_trunc('month', block_date)::date as month_start_date,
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
    select
        date_trunc('month', block_date)::date as month_start_date,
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
        a.month_start_date,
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
        on a.month_start_date = f.month_start_date
       and a.artemis_chain_id = f.artemis_chain_id
       and a.contract_address = f.contract_address
       and a.token_symbol = f.token_symbol
       and a.token_asset_class = f.token_asset_class
       and a.labeled_transfer_type = f.labeled_transfer_type
)

select
    month_start_date,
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
        coalesce(to_char(month_start_date, 'YYYY-MM-DD'), ''),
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
