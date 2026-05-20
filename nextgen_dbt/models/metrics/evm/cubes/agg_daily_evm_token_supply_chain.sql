-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
-- depends_on: {{ ref('vw_evm_address_balances_enriched') }}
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

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

-- depends_on: {{ ref('gold_chains_metadata') }}
{# Per-chain supply_start_date anchors live on gold_chains_metadata.supply_start_date —
   operator-controlled via chains_seed.csv. build_supply_date_spine CROSS JOINs the
   chains dim. See agg_daily_evm_token_supply for the full context. #}

{# --- Phase 2.2 chain-grain supply + holder cube ---
   Mirrors agg_daily_evm_token_supply at chain-only grain. Created per Chris tg 3631 audit +
   Lumbergh tg 3632 quality_hub violation triage — chain-grain holder_count is NOT
   sum-additive (cross-token wallets would double-count via SUM-of-contract-grain rollup),
   so a fresh COUNT(DISTINCT address) must be materialized at chain-grain. The quality_hub
   comparison `holders_nextgen` arm in agg_comparison_chain_date.sql now SELECTs from here
   rather than re-deriving against the enriched view.

   Display grain (3 dims, unique_combination_of_columns test):
     (block_date, artemis_chain_id, token_asset_class) — token_asset_class pinned to
     'stablecoin' in v1 via the cheat filter on the source CTE.

   Hash-key tuple (input to metric_hash):
     (block_date, artemis_chain_id, token_asset_class)

   §1.4 detection-bridge OMITTED at chain-grain — same rationale as agg_daily_evm_token_metrics_chain
   (no contract_address in target → bridge DELETE pred would parse-fail at MERGE time).
   Reclassification semantics: 7-day lookback catches recently-classified contracts via the
   cube-internal forward-fill; older reclassifications require --full-refresh. The post_hook
   update_metadata_recency + sibling watermark row in int_metadata_recency are RETAINED
   for run-health observability.

   Native-denominated metrics OMITTED — at chain-only grain the SUM aggregates across multiple
   tokens (USDT + USDC + DAI + …) and a single "native" value would mix denominations
   meaninglessly. Consumers needing native-denominated totals should query
   agg_daily_evm_token_metrics_chain_token (transfer-side) or agg_daily_evm_token_supply (contract-
   grain) and post-aggregate.

   Cheat filter — v1 ships with WHERE token_asset_class = 'stablecoin' on the source CTE.

   See documentation/plans/2026-04-22-metrics-mart-v1.md §1.3 (chain-grain pattern) +
   §2.2 (supply cube pattern); Chris tg 3631-3635 (audit + parallel-PR ratify). #}

{{ config(
    alias="daily_token_supply_chain",
    enabled=true,
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_date_range_pred_filter(
            lookback_days,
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
            'token_supply_chain',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_supply_chain',
            target_fqn='METRICS.EVM.daily_token_supply_chain',
            processed_chains=only_run_chains,
            target_has_contract_address=false
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_supply_chain", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "supply", "phase2", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Cube-internal forward-fill per Chris tg 3645+3647: read vw_evm_address_balances_enriched
-- directly, build [valid_from, valid_to_exclusive) intervals inline via LEAD, then JOIN
-- against the date_spine. Mirrors Peter's parity_agg_daily_evm_token_supply (commit 60f5d30e7)
-- and the production sibling agg_daily_evm_token_supply (same v2 refactor).
with enriched_intervals as (
    select
        ab.artemis_chain_id,
        ab.chain,
        ab.address,
        ab.contract_address,
        ab.token_asset_class,
        ab.balance_native,
        ab.balance_usd,
        coalesce(ab.balance_usd, ab.balance_native)            as balance_usd_legacy,
        ab.is_circulating_for_this_token,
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
    select
        ds.snapshot_date                            as block_date,
        ei.artemis_chain_id,
        ei.chain,
        ei.address,
        ei.token_asset_class,
        ei.balance_native,
        ei.balance_usd,
        ei.balance_usd_legacy,
        ei.is_circulating_for_this_token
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
        token_asset_class,

        -- _all flavor: full universe; chain-grain COUNT(DISTINCT address) deduplicates
        -- cross-token holders. Load-bearing reason the cube exists.
        sum(balance_usd)                                                                  as supply_usd_raw,
        count(distinct address)                                                           as holder_count_raw,

        -- _scrubbed flavor: Fork C5 umbrella applied — treasury/bridge/peg_stability_mechanism/premint
        -- zeroed via is_circulating_for_this_token. USD uses balance_usd_legacy
        -- (COALESCE-to-1 for pricing gaps, mirrors legacy `_all` waterfall).
        sum(case when is_circulating_for_this_token then balance_usd_legacy else 0 end)   as supply_usd_scrubbed,
        count(distinct case when is_circulating_for_this_token then address end)          as holder_count_scrubbed,

        -- holder_count_dust_filtered: COMPOSITIONAL — Fork C5 umbrella + $0.005 USD floor.
        -- Each suffix on the holder_count family adds a filter, not replaces (_raw → no
        -- filter; _scrubbed → Fork C5; _dust_filtered → Fork C5 + $0.005 USD floor).
        -- Matches legacy stablecoin_supply > 0 effective filter (Fork C5 zeroed upstream +
        -- 2-decimal precision dust floor). Chain-grain deduplication: cross-token wallets
        -- count once (same COUNT-DISTINCT discipline as holder_count_raw / _scrubbed).
        -- NULL balance_usd excluded — predicate evaluates NULL → not counted.
        count(distinct case when is_circulating_for_this_token and balance_usd >= 0.005 then address end) as holder_count_dust_filtered
    from stablecoin_balances
    group by 1, 2, 3, 4
)

select
    block_date,
    artemis_chain_id,
    chain,
    token_asset_class,

    supply_usd_raw,
    holder_count_raw,
    supply_usd_scrubbed,
    holder_count_scrubbed,
    holder_count_dust_filtered,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(supply_usd_raw::varchar, '0'),
        coalesce(holder_count_raw::varchar, '0'),
        coalesce(supply_usd_scrubbed::varchar, '0'),
        coalesce(holder_count_scrubbed::varchar, '0'),
        coalesce(holder_count_dust_filtered::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_supply
