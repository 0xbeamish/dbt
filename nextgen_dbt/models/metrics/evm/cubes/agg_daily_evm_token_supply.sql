-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
-- depends_on: {{ ref('vw_evm_address_balances_enriched') }}
-- depends_on: {{ ref('eoa_addresses') }}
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

{# --- Phase 1.4 detection bridge: asset_class reclassification (supply cube) ---
   Unchanged from the prior shape. When gold_protocol_contracts classifies a contract as
   stablecoin after the last successful run, the bridge widens both the snapshot-join
   filter (this cube's source CTE OR-group) and the DELETE predicate so historical dates
   for newly-in-scope contracts get surgically rewritten instead of duplicated.

   See `nextgen_dbt/models/core/evm/CLAUDE.md` "Detection Bridge Pattern" for invariants. #}
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_supply',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN SUPPLY'
  ) }}
{% endif %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

-- depends_on: {{ ref('gold_chains_metadata') }}
{# Per-chain supply_start_date anchors live on gold_chains_metadata.supply_start_date —
   operator-controlled via chains_seed.csv, propagated through the chains medallion.
   `build_supply_date_spine` CROSS JOINs the chains dim with a date generator to emit
   (chain, snapshot_date) tuples bounded below by supply_start_date and above by
   current_date. No bridge table, no session-temp, no parse-time run_query. #}

{{ config(
    alias="daily_token_supply",
    enabled=true,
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
    cluster_by=["block_date", "artemis_chain_id"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'token_supply',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_supply", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "supply", "phase2", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 2.2 of metrics-mart v1 — circulating supply via FORWARD-FILLED address balances.
--
-- v2 architecture per Chris ratify tg 3645+3647: forward-fill happens at CALCULATION TIME
-- inside this cube, NOT as a separate view layer. Mirrors Peter's parity sibling
-- parity_agg_daily_evm_token_supply (commit 60f5d30e7). The retired snapshot view
-- (vw_evm_address_balances_snapshot) was a saved-SQL stage with no materialization
-- benefit — the same LEAD-over-enriched compute happens inline here.
--
-- Source semantics: every balance row covers a single holder address on a single
-- (date, contract, chain). Aggregating to the (date, chain, contract, asset_class) grain
-- via SUM gives total supply (treasury + bridge addresses included to match legacy
-- stablecoin_supply convention; consumers excluding reserves filter on
-- `is_circulating_for_this_token = TRUE` at query time on the labeled view).
--
-- Prior bug (pre-ART-7631): the cube SUMmed vw_evm_address_balances_labeled directly,
-- but the event-driven base emits one row per (address, contract) only on dates with
-- transfer activity. Dormant holders were invisible on dormant days, causing daily
-- supply to oscillate wildly (USDT showed -$82B on 2026-05-08 vs legacy's stable ~$84B).
--
-- The cube-internal pattern: read vw_evm_address_balances_enriched (canonical event-
-- driven view), build [valid_from, valid_to_exclusive) intervals inline via LEAD, then
-- INNER JOIN against build_supply_date_spine for point-in-time snapshots over dormant
-- holders. For each snapshot_date, every address whose interval covers that date
-- contributes its balance to the supply SUM.
--
-- is_wallet (for p2p_supply computation) is sourced via LEFT JOIN to eoa_addresses
-- inside the enriched_intervals CTE — same shape as vw_evm_address_balances_labeled.
-- The parity sibling does NOT need is_wallet (no p2p_* metrics), so it skips the EOA
-- join; this production cube exposes p2p_* + total variants, so the EOA join is required.
--
-- balance_native > 0 filter at the join level drops:
--   - Sub-dollar float-precision noise (~25 tokens — float cumulative sums in
--     fact_evm_address_balances lose precision in the low bits; per-token total negative
--     leak is well below $0.01 but spread across 100s-1000s of addresses).
--   - Historical bad-data zombies (e.g., TUSD 2019 proxy migration artifacts; see
--     Artemis-xyz/dbt#4550). These are real on-chain discrepancies that the legacy
--     pipeline's positive-only convention already silently elides.
--   - Mint-extraction misattributions where synthesized rows credit the wrong addresses
--     (see Artemis-xyz/dbt#4548, #4549). The negative residuals don't drag totals here.
--
-- Detection bridge + chain-scope plumbing (only_run_chains, fully_backfill_chains,
-- backfill_start/end_date, _sc_detected_contracts bridge) is unchanged.
--
-- token_symbol tie-break — preserved. The enriched view inherits token_symbol from
-- vw_coingecko_daily_token_observations_by_chain, where SCD2 churn can produce multiple
-- symbol values for the same (date, chain, contract). Excluding token_symbol from the
-- GROUP BY and resolving via MAX(token_symbol) keeps metric_hash deterministic across
-- churn. (See Bolton I6 / claude[bot] correctness item #1.)

with enriched_intervals as (
    -- Inline forward-fill interval construction (replaces the retired
    -- vw_evm_address_balances_snapshot view per Chris tg 3645+3647). Each row in the
    -- event-driven enriched view becomes a half-open interval starting at its activity
    -- date and ending at the next activity date for the same (chain, address, contract).
    -- The last interval extends to '9999-12-31' so the latest balance is forward-filled
    -- through the current snapshot window.
    --
    -- LEFT JOIN to eoa_addresses adds is_wallet — needed downstream for p2p_supply and
    -- p2p_holder_count. Mirrors the EOA join in vw_evm_address_balances_labeled.
    --
    -- Pre-filter `token_asset_class = 'stablecoin'` matches the cube's cheat filter
    -- (Phase 2.2 v1 scope) and reduces the LEAD partition surface.
    select
        ab.artemis_chain_id,
        ab.chain,
        ab.address,
        ab.contract_address,
        ab.token_symbol,
        ab.token_asset_class,
        ab.balance_native,
        ab.balance_usd,
        eoa.address is not null                                as is_wallet,
        ab.block_date                                          as valid_from,
        coalesce(
            lead(ab.block_date) over (
                partition by ab.artemis_chain_id, ab.address, ab.contract_address
                order by ab.block_date
            ),
            date '9999-12-31'
        )                                                      as valid_to_exclusive
    from {{ ref('vw_evm_address_balances_enriched') }} ab
    left join {{ ref('eoa_addresses') }} eoa
        on ab.address = eoa.address
        and ab.chain = eoa.chain
    where ab.token_asset_class = 'stablecoin'
),

date_spine as (
    {{ build_supply_date_spine(
        lookback_days,
        fully_backfill_chains=fully_backfill_chains,
        backfill_start_date=backfill_start_date,
        backfill_end_date=backfill_end_date
    ) }}
),

stablecoin_balances as (
    -- Forward-filled per-address balance at each block_date in scope.
    --
    -- Filter ordering mirrors the prior cube's CTE shape (only_run_chains AND-wrap outside
    -- the OR-group; lookback / bridge / fully_backfill / explicit-window inside):
    select
        ds.snapshot_date                            as block_date,
        ei.artemis_chain_id,
        ei.chain,
        ei.contract_address,
        ei.address,
        ei.is_wallet,
        ei.token_symbol,
        ei.token_asset_class,
        ei.balance_native,
        ei.balance_usd
    from date_spine ds
    inner join enriched_intervals ei
        on  ds.chain         = ei.chain
        and ds.snapshot_date >= ei.valid_from
        and ds.snapshot_date <  ei.valid_to_exclusive
    where ei.balance_native > 0
      {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains, table_alias='ei') }}
      {%- endif %}
      {%- if not flags.FULL_REFRESH %}
      -- Date-scope OR-group mirrors the prior CTE shape. The macro can emit a wider
      -- date_spine (all-time when fully_backfill_chains is set), so the per-row gate
      -- below restricts to the right surface — lookback by default, widened for
      -- bridge contracts / fully-backfill chains / explicit-window backfills.
      -- In full-refresh, the macro's Mode 4 (per-chain min_dt → max_dt anchor) already
      -- emits the full per-chain spine; this OR-group is redundant and is skipped.
      -- The `or 7` Jinja-guard on lookback_days is defensive against None-leak (Phase 1
      -- ops failure 2026-05-14 root cause; see PR body).
      and (
          ds.snapshot_date >= dateadd(day, -{{ lookback_days or 7 }}, sysdate()::date)
          {%- if is_incremental() and needs_model_build() %}
          {%- set bridge_has_rows = is_bridge_populated('_sc_detected_contracts') %}
          {%- if bridge_has_rows %}
          or ei.contract_address in (select contract_address from _sc_detected_contracts)
          {%- endif %}
          {%- endif %}
          {%- if fully_backfill_chains|length > 0 %}
          or {{ build_chain_in_clause(fully_backfill_chains, table_alias='ei') }}
          {%- endif %}
          {%- if backfill_start_date is not none and backfill_end_date is not none %}
          or (ds.snapshot_date >= date '{{ backfill_start_date }}'
              and ds.snapshot_date <= date '{{ backfill_end_date }}')
          {%- endif %}
      )
      {%- endif %}
),

daily_supply as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_asset_class,
        max(token_symbol) as token_symbol,  -- tie-break across SCD2 token_symbol churn (see header)

        -- balance_native is FLOAT on the enriched view (raw / 10^decimals); cast SUM to FLOAT
        -- to match schema.yml data_type=float contract (FIXED vs REAL otherwise mismatches).
        sum(balance_usd) as supply_usd,
        sum(balance_native)::float as supply_native,
        sum(case when is_wallet then balance_usd else 0 end) as p2p_supply_usd,
        sum(case when is_wallet then balance_native else 0 end)::float as p2p_supply_native,

        -- Distinct-count discipline: holder counts are recomputed fresh at this grain
        -- against the per-address forward-filled source. balance_native > 0 is already
        -- filtered above, so `count(distinct address)` suffices.
        count(distinct address) as holder_count,
        count(distinct case when is_wallet then address end) as p2p_holder_count
    from stablecoin_balances
    group by 1, 2, 3, 4, 5
)

select
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    token_asset_class,

    supply_usd,
    supply_native,
    p2p_supply_usd,
    p2p_supply_native,
    holder_count,
    p2p_holder_count,

    -- Hash-key tuple: (block_date, artemis_chain_id, contract_address, token_asset_class) per plan §2.2 + Bolton I6.
    -- token_symbol is a display column resolved from the current SCD2 dim row and is NOT in the hash — a symbol rename would otherwise double historical rows.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(supply_usd::varchar, '0'),
        coalesce(supply_native::varchar, '0'),
        coalesce(p2p_supply_usd::varchar, '0'),
        coalesce(p2p_supply_native::varchar, '0'),
        coalesce(holder_count::varchar, '0'),
        coalesce(p2p_holder_count::varchar, '0')
    )) as value_hash,

    -- Freshness columns per plan §1.6 (populated via SELECT, not Snowflake column DEFAULT — dbt delete+insert provides every column from staging).
    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_supply
