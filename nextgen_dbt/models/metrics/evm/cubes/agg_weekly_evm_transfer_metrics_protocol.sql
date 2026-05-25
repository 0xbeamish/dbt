-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=49) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# --- Phase 1.9 weekly rollup of agg_daily_evm_transfer_metrics_protocol (Phase 5 entity-family sibling) ---
   Cross-chain protocol-entity rollup at weekly grain. Additive metrics SUM from the daily
   sibling cube; distinct-count metrics (unique_senders, unique_receivers) recompute fresh
   against vw_evm_token_transfers_labeled at the rollup grain per §A5 ratification — DIRECT
   -from-labeled-view avoids sum-of-distinct double-count.

   §1.4 detection bridge OMITTED (rollup cubes). Native-denominated metrics OMITTED — pure
   protocol grain aggregates across contracts AND across chains (mixed denomination + chain).
   Same rationale as the daily sibling.

   Chainless DELETE pred — `build_chain_date_range_pred_filter(target_has_chain_column=false)`
   emits a date-only predicate (no chain OR / chain AND clauses). Partial-chain runs
   produce INCOMPLETE cross-chain protocol rollups in the lookback window; same operational
   stance as the daily sibling — full-refresh is the safe re-mat path for cross-chain shape
   correction.

   only_run_chains still applies at the labeled-view source filter (chain column exists on
   the source even though target is chainless) — restricts both the additive lookup against
   the daily cube (where it controls staging scope via build_chain_in_clause on the daily's
   `chain` column) and the fresh_dau labeled-view scan. #}

{{ config(
    alias="weekly_transfer_metrics_protocol",
    enabled=false,
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_range_pred_filter(
            lookback_days,
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            date_column='week_start_date',
            target_has_chain_column=false
        )
    ],
    cluster_by=["week_start_date", "artemis_protocol_id"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'weekly_transfer_metrics_protocol',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection',
            cadence='weekly'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_weekly_metrics", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "entity_grain", "chainless", "weekly", "phase5", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- depends_on: {{ ref('agg_daily_evm_transfer_metrics_protocol') }}
-- depends_on: {{ ref('vw_evm_token_transfers_labeled') }}

with additive as (
    -- Daily cube has no chain column at this grain. only_run_chains / fully_backfill_chains
    -- still apply via chain semantics in the upstream daily cube — but the daily cube also
    -- has no chain column, so this rollup CTE cannot apply build_chain_in_clause directly.
    -- Chain scope is enforced one layer up at daily-cube materialization; this rollup is a
    -- pure additive aggregation over the daily cube's full output.
    select
        date_trunc('week', block_date)::date as week_start_date,
        artemis_protocol_id,
        max(protocol_code) as protocol_code,
        max(protocol_name) as protocol_name,

        sum(transfer_volume_usd_raw) as transfer_volume_usd_raw,
        sum(transfer_volume_usd_scrubbed) as transfer_volume_usd_scrubbed,
        sum(transfer_count_raw) as transfer_count_raw,
        sum(transfer_count_scrubbed) as transfer_count_scrubbed,
        sum(unique_transactions) as unique_transactions,

        sum(mint_volume_usd) as mint_volume_usd,
        sum(burn_volume_usd) as burn_volume_usd,
        sum(release_volume_usd) as release_volume_usd,
        sum(deposit_volume_usd) as deposit_volume_usd,

        max(block_date) as data_through_date
    from {{ ref('agg_daily_evm_transfer_metrics_protocol') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
),

contract_to_entity as (
    select
        artemis_chain_id,
        lower(contract_address) as contract_address,
        artemis_protocol_id
    from {{ ref('gold_protocol_contracts') }}
    where is_current = true
      and asset_class = 'stablecoin'
      and artemis_protocol_id is not null
),

labeled_scoped as (
    -- only_run_chains / fully_backfill_chains DO apply at the labeled-view source — chain
    -- column exists here even though target is chainless. Same shape as daily chainless
    -- siblings (see agg_daily_evm_transfer_metrics_protocol).
    select
        block_date,
        artemis_chain_id,
        contract_address,
        from_address,
        to_address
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
),

fresh_dau as (
    -- Distinct counts (unique_senders, unique_receivers) are NOT additive across days —
    -- recompute fresh at the weekly grain (DIRECT-from-labeled-view per §A5). Cross-chain
    -- collapse: COUNT DISTINCT runs over all in-scope chains for each (week, protocol)
    -- tuple.
    select
        date_trunc('week', ls.block_date)::date as week_start_date,
        e.artemis_protocol_id,

        count(distinct ls.from_address) as unique_senders,
        count(distinct ls.to_address) as unique_receivers
    from labeled_scoped ls
    join contract_to_entity e
        on ls.artemis_chain_id = e.artemis_chain_id
       and lower(ls.contract_address) = e.contract_address
    group by 1, 2
),

joined as (
    select
        a.week_start_date,
        a.artemis_protocol_id,
        a.protocol_code,
        a.protocol_name,

        a.transfer_volume_usd_raw,
        a.transfer_volume_usd_scrubbed,
        a.transfer_count_raw,
        a.transfer_count_scrubbed,
        a.unique_transactions,
        f.unique_senders as unique_senders_raw,
        f.unique_receivers,
        a.mint_volume_usd,
        a.burn_volume_usd,
        a.release_volume_usd,
        a.deposit_volume_usd,
        a.data_through_date
    from additive a
    left join fresh_dau f
        on a.week_start_date = f.week_start_date
       and a.artemis_protocol_id = f.artemis_protocol_id
)

select
    week_start_date,
    artemis_protocol_id,
    protocol_code,
    protocol_name,

    transfer_volume_usd_raw,
    transfer_volume_usd_scrubbed,
    transfer_count_raw,
    transfer_count_scrubbed,
    unique_transactions,
    unique_senders_raw,
    unique_receivers,
    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    -- Hash-key tuple: (week_start_date, artemis_protocol_id). protocol_code / protocol_name
    -- excluded — SCD2 display per Bolton I6.
    md5(concat_ws('|',
        coalesce(to_char(week_start_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_protocol_id, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_raw::varchar, '0'),
        coalesce(transfer_volume_usd_scrubbed::varchar, '0'),
        coalesce(transfer_count_raw::varchar, '0'),
        coalesce(transfer_count_scrubbed::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_raw::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from joined
