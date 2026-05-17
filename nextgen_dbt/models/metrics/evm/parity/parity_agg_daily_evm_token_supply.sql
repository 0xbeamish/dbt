-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
-- depends_on: {{ ref('vw_evm_address_balances_enriched') }}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins. #}
{%- set only_run_chains = var('only_run_chains', []) -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# --- Phase 1.4 detection bridge: asset_class reclassification (parity supply cube) ---
   Mirrors the bridge plumbing in the production sibling (agg_daily_evm_token_supply). When
   gold_protocol_contracts reclassifies a contract as stablecoin after the last successful
   run, the bridge widens both the source CTE filter and the DELETE predicate so
   historical dates for newly-in-scope contracts get surgically rewritten.

   Parity-specific watermark `token_supply_parity` is separate from production
   `token_supply`. Detection bridge `_sc_detected_contracts` is shared via the canonical
   run_stablecoin_detection macro. #}
{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='token_supply_parity',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN SUPPLY PARITY (cube-internal forward-fill + Fork F)'
  ) }}
{% endif %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

-- depends_on: {{ ref('gold_chains_metadata') }}
{# Per-chain supply_start_date anchors live on gold_chains_metadata.supply_start_date —
   operator-controlled via chains_seed.csv. build_supply_date_spine CROSS JOINs the
   chains dim. See agg_daily_evm_token_supply for the full context. #}

{{ config(
    alias="parity_daily_token_supply",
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
            'token_supply_parity',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_supply_parity',
            target_fqn='METRICS.EVM.parity_daily_token_supply',
            processed_chains=only_run_chains
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_supply_parity", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm_parity",
    tags=["metrics", "stablecoin", "supply", "phase2", "parity", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Parity sibling of agg_daily_evm_token_supply. CUBE-INTERNAL forward-fill (no snapshot
-- view dependency) — reads the canonical event-driven `vw_evm_address_balances_enriched`
-- directly, computes [valid_from, valid_to_exclusive) intervals inline via LEAD, and
-- joins against a date_spine for point-in-time snapshots over dormant holders. Mirrors
-- the architectural principle ratified Chris tg 3645+3647: forward-fill is a
-- calculation-time concern, not a view-layer concern.
--
-- The event-driven base (`fact_evm_address_balances` -> `vw_evm_address_balances_enriched`)
-- emits one row per (address, contract) ONLY on dates with transfer activity. Direct
-- consumers see dormant holders disappear on dormant days. The inline-interval pattern
-- exposes each activity row as a half-open interval [valid_from, valid_to_exclusive)
-- — the address's balance is the current value across that range until the next
-- activity row closes it. Joining against a date_spine materializes the forward-filled
-- snapshot.
--
-- The Fork F filter mirrors legacy
-- `macros/stablecoins/stablecoin_metrics_automatic_labels.sql:12-39`: addresses
-- registered in `gold_protocol_contracts` with
-- `contract_type IN ('treasury', 'bridge', 'pegkeeper', 'premint')` for this token
-- contribute 0 to parity supply / holder metrics (CASE-WHEN zeroing inside the
-- SUM/COUNT). The umbrella predicate is sourced from
-- `vw_evm_address_balances_enriched.is_circulating_for_this_token`, which carries
-- the full Fork C5 umbrella post #4580 (positive-case flag; TRUE for non-reserve
-- addresses). Restores the legacy "exclude reserve-style addresses from circulating
-- supply" semantic that the production cube intentionally does NOT apply.
--
-- Compared in tests against legacy
-- `agg_daily_stablecoin_breakdown_with_labels_silver` directly (the legacy
-- comparison-view source per Peter Lens 1 §4 per-metric impact map). Production cube
-- stays nextgen-correct; this cube applies legacy methodology for parity comparison.
--
-- Hash-key tuple: (block_date, artemis_chain_id, contract_address, token_asset_class)
-- — matches production sibling for grain-row alignment.
--
-- balance_native > 0 filter at the join level drops:
--   - Sub-dollar float-precision noise in fact_evm_address_balances credit-debit
--     cumulative sums.
--   - Historical bad-data zombies (legacy positive-only convention's silent elision).
--   - Mint-extraction misattribution residuals.

with enriched_intervals as (
    -- Inline forward-fill interval construction (replaces the retired
    -- vw_evm_address_balances_snapshot view). Each row in the event-driven enriched
    -- view becomes a half-open interval starting at its activity date and ending
    -- at the next activity date for the same (chain, address, contract). The last
    -- interval extends to '9999-12-31' so the latest balance is forward-filled
    -- through the current snapshot window.
    --
    -- Pre-filter `token_asset_class = 'stablecoin'` matches the cube's cheat filter
    -- (Phase 2.2 v1 scope) and reduces the LEAD partition surface. Per-(chain,
    -- address, contract) partition is correct — different contracts on the same
    -- address are separate partitions, so interval close-out doesn't cross-contaminate.
    select
        ab.artemis_chain_id,
        ab.chain,
        ab.address,
        ab.contract_address,
        ab.token_symbol,
        ab.token_asset_class,
        ab.is_circulating_for_this_token,
        ab.balance_native,
        ab.balance_usd,
        ab.block_date                                          as valid_from,
        coalesce(
            lead(ab.block_date) over (
                partition by ab.artemis_chain_id, ab.address, ab.contract_address
                order by ab.block_date
            ),
            date '9999-12-31'
        )                                                      as valid_to_exclusive
    from {{ ref('vw_evm_address_balances_enriched') }} ab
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
    -- Mirrors the production sibling's source CTE shape (only_run_chains AND-wrap
    -- outside the OR-group; lookback / bridge / fully_backfill / explicit-window
    -- inside).
    --
    -- `is_circulating_for_this_token` is carried from the enriched view (positive
    -- case of the predicate `contract_type IN ('treasury', 'bridge', 'pegkeeper',
    -- 'premint')` post #4580 Fork C5 widening; TRUE for non-reserve addresses).
    -- The CASE-WHEN in daily_supply zeros this address's contribution when the
    -- flag is FALSE.
    select
        ds.snapshot_date                                       as block_date,
        ei.artemis_chain_id,
        ei.chain,
        ei.contract_address,
        ei.address,
        ei.is_circulating_for_this_token,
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
      -- In full-refresh, macro Mode 4 emits the full per-chain spine; OR-group skipped.
      -- `or 7` Jinja-guard on lookback_days is defensive vs None-leak (Phase 1 root cause).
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
    -- Aggregate with Fork F CASE-WHEN zeroing: addresses where
    -- `is_circulating_for_this_token = FALSE` contribute 0 to the SUM/COUNT. Mirrors
    -- legacy `stablecoin_metrics_automatic_labels.sql:12-39` row-level zeroing of
    -- stablecoin_supply for premint/bridge dim members.
    --
    -- COUNT(DISTINCT address) uses a CASE-WHEN inside DISTINCT to count addresses
    -- only when circulating — reserve addresses contribute NULL which COUNT(DISTINCT)
    -- ignores. Matches legacy `stablecoin_tokenholder_count` semantic.
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_asset_class,
        max(token_symbol)                                                                       as token_symbol,
        sum(case when is_circulating_for_this_token then balance_usd else 0 end)                as parity_supply_usd,
        sum(case when is_circulating_for_this_token then balance_native else 0 end)::float      as parity_supply_native,
        count(distinct case when is_circulating_for_this_token then address end)                as parity_holder_count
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

    parity_supply_usd,
    parity_supply_native,
    parity_holder_count,

    -- Hash-key tuple matches production sibling. token_symbol is a display column
    -- resolved from the current SCD2 dim row and is NOT in the hash — a symbol
    -- rename would otherwise double historical rows.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(parity_supply_usd::varchar, '0'),
        coalesce(parity_supply_native::varchar, '0'),
        coalesce(parity_holder_count::varchar, '0')
    )) as value_hash,

    -- Freshness columns per plan §1.6.
    current_timestamp::timestamp_ntz                                                        as computed_at,
    block_date                                                                              as data_through_date,
    current_timestamp::timestamp_ntz                                                        as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %}                                as is_backfill_in_progress
from daily_supply
