-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=49) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# --- Phase 1.9 weekly rollup of agg_daily_evm_transfer_metrics_symbol_transfer_type (§1.3 sibling) ---
   Additive metrics SUM from the daily sibling cube; distinct-count metrics recompute
   fresh against vw_evm_token_transfers_labeled at the rollup grain per §A5 ratification
   (2026-04-23 11:17 UTC).

   §1.4 detection bridge OMITTED (rollup cubes — see agg_weekly_evm_token_transfer_metrics).
   Native-denominated metrics RETAINED — single contract_address per row keeps "native"
   denomination unambiguous. Chain disambiguation via contract_address (no chain column
   in this grain — same convention as the daily sibling). #}

{{ config(
    alias="weekly_transfer_metrics_symbol_transfer_type",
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
    cluster_by=["week_start_date", "contract_address"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'weekly_transfer_metrics_symbol_transfer_type',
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
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        -- _observed flavor — additive from the daily cube's `_observed` columns.
        sum(transfer_volume_usd_observed) as transfer_volume_usd_observed,
        sum(transfer_volume_native_observed)::float as transfer_volume_native,
        sum(transfer_count_observed) as transfer_count_observed,
        sum(unique_transactions_observed) as unique_transactions,

        -- _filtered flavor — additive from the daily cube's `_filtered` columns. Legacy
        -- `_all` filter set (no mint/burn carve-out — transfer_type IS in grain) is baked
        -- into the daily cube's columns; the weekly rollup is a pure additive SUM and
        -- preserves the same semantic.
        sum(transfer_volume_usd_filtered) as transfer_volume_usd_filtered,
        sum(transfer_count_filtered) as transfer_count_filtered,
        -- NOTE: unique_senders_filtered CANNOT be SUM'd across days (COUNT DISTINCT is not
        -- closed under SUM). Weekly DAU stays computed via fresh_dau CTE below (observed flavor
        -- only). If/when the §1.9 enable-PR ratifies these rollups, add a `_filtered`
        -- DAU CTE re-computing against the labeled view with the same amount_usd_legacy > 0 filter.

        sum(mint_volume_usd_observed) as mint_volume_usd,
        sum(mint_volume_native_observed)::float as mint_volume_native,
        sum(burn_volume_usd_observed) as burn_volume_usd,
        sum(burn_volume_native_observed)::float as burn_volume_native,
        sum(release_volume_usd_observed) as release_volume_usd,
        sum(release_volume_native_observed)::float as release_volume_native,
        sum(deposit_volume_usd_observed) as deposit_volume_usd,
        sum(deposit_volume_native_observed)::float as deposit_volume_native,

        max(block_date) as data_through_date,
        array_agg(distinct chain) within group (order by chain) as contributing_chains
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
    group by 1, 2, 3, 4, 5
),

fresh_dau as (
    select
        date_trunc('week', block_date)::date as week_start_date,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        count(distinct chain || '|' || lower(from_address)) as unique_senders,
        count(distinct chain || '|' || lower(to_address)) as unique_receivers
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
    group by 1, 2, 3, 4, 5
),

joined as (
    select
        a.week_start_date,
        a.contract_address,
        a.token_symbol,
        a.token_asset_class,
        a.labeled_transfer_type,
        a.contributing_chains,
        array_size(a.contributing_chains) as contributing_chain_count,
        case
            when array_size(a.contributing_chains) = 0 then 'no_chains'
            else 'evm_chains:' || array_to_string(a.contributing_chains, ',')
        end as chain_scope_label,
        md5(array_to_string(a.contributing_chains, '|')) as chain_scope_hash,

        a.transfer_volume_usd_observed,
        a.transfer_volume_usd_filtered,
        a.transfer_volume_native,
        a.transfer_count_observed,
        a.transfer_count_filtered,
        a.unique_transactions,
        f.unique_senders as unique_senders_observed,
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
       and a.contract_address = f.contract_address
       and a.token_symbol = f.token_symbol
       and a.token_asset_class = f.token_asset_class
       and a.labeled_transfer_type = f.labeled_transfer_type
)

select
    week_start_date,
    contract_address,
    token_symbol,
    token_asset_class,
    labeled_transfer_type,
    contributing_chains,
    contributing_chain_count,
    chain_scope_label,
    chain_scope_hash,

    transfer_volume_usd_observed,
    transfer_volume_usd_filtered,
    transfer_volume_native,
    transfer_count_observed,
    transfer_count_filtered,
    unique_transactions,
    unique_senders_observed,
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
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_volume_native::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(chain_scope_hash, ''),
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
