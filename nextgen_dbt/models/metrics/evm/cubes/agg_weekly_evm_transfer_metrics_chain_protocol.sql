-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=49) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}

{# --- Phase 1.9 weekly rollup of agg_daily_evm_transfer_metrics_chain_protocol (Phase 5 entity-family sibling) ---
   Additive metrics SUM from the daily sibling cube; distinct-count metrics (unique_senders,
   unique_receivers) recompute fresh against vw_evm_token_transfers_labeled at the rollup
   grain per §A5 ratification (2026-04-23 11:17 UTC) — DIRECT-from-labeled-view avoids
   sum-of-distinct double-count.

   §1.4 detection bridge OMITTED (rollup cubes — see agg_weekly_evm_token_transfer_metrics).
   Native-denominated metrics OMITTED — chain × protocol grain aggregates across all of a
   protocol's contracts on a chain. Protocols span multiple denominations (Tether ships
   USDT + EURT + XAUT — USD, EUR, gold-ounces); summing native across them would mix
   denominations. Same rationale as the daily sibling.

   chain included as denormalized companion to artemis_chain_id so
   build_chain_date_range_pred_filter's chain-IN partition-pruning AND clause can target
   per-chain backfill shards. Excluded from metric_hash (1-to-1 derivative of
   artemis_chain_id). #}

{{ config(
    alias="weekly_transfer_metrics_chain_protocol",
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
    cluster_by=["week_start_date", "artemis_chain_id"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'weekly_transfer_metrics_chain_protocol',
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
    tags=["metrics", "stablecoin", "entity_grain", "weekly", "phase5", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- depends_on: {{ ref('agg_daily_evm_transfer_metrics_chain_protocol') }}
-- depends_on: {{ ref('vw_evm_token_transfers_labeled') }}

with additive as (
    select
        date_trunc('week', block_date)::date as week_start_date,
        artemis_chain_id,
        chain,
        artemis_protocol_id,
        max(protocol_code) as protocol_code,
        max(protocol_name) as protocol_name,

        sum(transfer_volume_usd_observed) as transfer_volume_usd_observed,
        sum(transfer_volume_usd_filtered) as transfer_volume_usd_filtered,
        sum(transfer_count_observed) as transfer_count_observed,
        sum(transfer_count_filtered) as transfer_count_filtered,
        sum(unique_transactions) as unique_transactions,

        sum(mint_volume_usd) as mint_volume_usd,
        sum(burn_volume_usd) as burn_volume_usd,
        sum(release_volume_usd) as release_volume_usd,
        sum(deposit_volume_usd) as deposit_volume_usd,

        max(block_date) as data_through_date
    from {{ ref('agg_daily_evm_transfer_metrics_chain_protocol') }}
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
    group by 1, 2, 3, 4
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
    -- Stage the labeled view scoped to lookback + only_run_chains / fully_backfill_chains.
    -- only_run_chains is honored at the labeled-view source (chain column exists here even
    -- though target table has no chain column at this grain — wait, this grain HAS chain).
    select
        block_date,
        artemis_chain_id,
        chain,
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
    -- they must be recomputed fresh at the weekly grain against the labeled view (§A5,
    -- DIRECT-from-labeled-view avoids sum-of-distinct double-count). Emitted as `_observed`
    -- (no _filtered filter at this fresh-recompute layer; scrubbed-DAU at weekly grain
    -- deferred until QH demand surfaces).
    select
        date_trunc('week', ls.block_date)::date as week_start_date,
        ls.artemis_chain_id,
        e.artemis_protocol_id,

        count(distinct ls.from_address) as unique_senders,
        count(distinct ls.to_address) as unique_receivers
    from labeled_scoped ls
    join contract_to_entity e
        on ls.artemis_chain_id = e.artemis_chain_id
       and lower(ls.contract_address) = e.contract_address
    group by 1, 2, 3
),

joined as (
    select
        a.week_start_date,
        a.artemis_chain_id,
        a.chain,
        a.artemis_protocol_id,
        a.protocol_code,
        a.protocol_name,

        a.transfer_volume_usd_observed,
        a.transfer_volume_usd_filtered,
        a.transfer_count_observed,
        a.transfer_count_filtered,
        a.unique_transactions,
        f.unique_senders as unique_senders_observed,
        f.unique_receivers,
        a.mint_volume_usd,
        a.burn_volume_usd,
        a.release_volume_usd,
        a.deposit_volume_usd,
        a.data_through_date
    from additive a
    left join fresh_dau f
        on a.week_start_date = f.week_start_date
       and a.artemis_chain_id = f.artemis_chain_id
       and a.artemis_protocol_id = f.artemis_protocol_id
)

select
    week_start_date,
    artemis_chain_id,
    chain,
    artemis_protocol_id,
    protocol_code,
    protocol_name,

    transfer_volume_usd_observed,
    transfer_volume_usd_filtered,
    transfer_count_observed,
    transfer_count_filtered,
    unique_transactions,
    unique_senders_observed,
    unique_receivers,
    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    -- Hash-key tuple: (week_start_date, artemis_chain_id, artemis_protocol_id).
    -- protocol_code / protocol_name excluded — SCD2 display columns per Bolton I6 (a protocol
    -- rebrand would otherwise generate a different hash and create a duplicate row).
    -- chain excluded — denormalized 1-to-1 from artemis_chain_id.
    md5(concat_ws('|',
        coalesce(to_char(week_start_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(artemis_protocol_id, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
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
