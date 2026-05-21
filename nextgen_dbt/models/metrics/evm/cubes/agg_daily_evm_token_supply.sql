-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
-- depends_on: {{ ref('gold_protocol_contracts_token_relationships') }}
-- depends_on: {{ ref('vw_evm_address_balances_enriched') }}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_chain_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Lifecycle parity with native_transfers_enabled_chains; remove macro once all chains validate. #}
{%- set only_run_chains = require_chain_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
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
-- COMPONENT-ENUMERATION design (2026-05-20 ADR, view-layer canonical):
--   `total_*`              = full universe; every holder counted (rename of prior _raw)
--   `bridged_*`            = contract_type='bridge' + relationship_type='token_bridge_lock'
--   `treasury_*`           = contract_type='treasury' + relationship_type='token_issuer_held'
--   `premint_*`            = contract_type='premint' + relationship_type='token_issuer_held'
--   `peg_stability_*`      = contract_type='peg_stability_mechanism' + relationship_type='token_issuer_held'
--   `wrap_mint_*`          = contract_type='wrapper' + relationship_type='token_wrap_mint'
--
-- All 5 component classifications are emitted upstream as per-component boolean columns
-- on `vw_evm_address_balances_enriched` (is_bridged_for_this_token / is_treasury_for_this_token /
-- is_premint_for_this_token / is_peg_stability_for_this_token / is_wrap_mint_for_this_token),
-- next to the existing `is_circulating_for_this_token__scrubbed` umbrella flag. The cube
-- consumes those booleans directly; classification logic lives in the view per the
-- architectural principle in nextgen_dbt/models/core/evm/CLAUDE.md
-- ("base tables don't store dim classifications; views re-join to dims for current truth").
--
-- The cube's prior inline LEFT JOIN + BOOL_OR pre-aggregation against the crosswalk was
-- collapsed into view-layer SELECTs per Chris's review on PR #4988. Single source of
-- truth: vw_evm_address_balances_enriched. See ADR for the consolidation rationale.
--
-- Circulating supply is NOT emitted by this cube — derived at the comparison-view layer
-- via `circulating_residual(metric_suffix)` macro as `total - sum(5 components)`.
--
-- v2 forward-fill architecture: LEAD-based half-open intervals via the canonical event-
-- driven `vw_evm_address_balances_enriched`. Uniqueness invariant on the enriched view
-- is enforced by the upstream test `unique_combination_of_columns` on
-- (chain, address, contract_address, block_date) — no cube-side QUALIFY dedup needed.
--
-- Source semantics: every balance row covers a single holder address on a single
-- (date, contract, chain). Aggregating to the (date, chain, contract, asset_class) grain
-- via SUM gives total supply. Per-component SUMs/COUNT-DISTINCTs apply the view-derived
-- boolean flags at aggregation time.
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
--
-- Intraday-mat hazard: CG daily price observation finalizes T+1. LEFT JOIN
-- to vw_coingecko_daily_token_observations_by_chain returns NULL when the
-- daily row is absent so sum(balance_usd) under-states total_supply_usd on the
-- current date. lookback_days=7 self-heals on next standard cron pass. See
-- ../../../documentation/metrics/definitions/supply.md for full mechanics.

with enriched_intervals as (
    -- Inline forward-fill interval construction. Reads the per-component booleans
    -- directly from the enriched view; no classification JOINs at this layer.
    select
        ab.artemis_chain_id,
        ab.chain,
        ab.address,
        ab.contract_address,
        ab.token_symbol,
        ab.token_asset_class,
        ab.peg_currency,
        ab.balance_native,
        ab.balance_usd,
        ab.is_bridged_for_this_token        as is_bridged,
        ab.is_treasury_for_this_token       as is_treasury,
        ab.is_premint_for_this_token        as is_premint,
        ab.is_peg_stability_for_this_token  as is_peg_stability,
        ab.is_wrap_mint_for_this_token      as is_wrap_mint,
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
    select
        ds.snapshot_date                            as block_date,
        ei.artemis_chain_id,
        ei.chain,
        ei.contract_address,
        ei.address,
        ei.token_symbol,
        ei.token_asset_class,
        ei.balance_native,
        -- USD fallback gated to 1:1-USD-pegged stablecoins (PR #5015 + claude[bot] review).
        -- CG-absent USD-pegged stablecoins (M, USDS/USDL pre-CG-listing) recover via
        -- balance_native ≈ $1. Non-USD-pegged stablecoins (agEUR/EURT/EURS/XCHF/GYEN/JPYC)
        -- fall through to NULL — prevents silent FX overstatement until per-currency FX
        -- classification lands (#5014). THIS IS A 1:1 USD-PEG APPROXIMATION THAT NEEDS
        -- REVISITING; these models MUST ONLY run for stablecoins while this is in effect.
        coalesce(ei.balance_usd, case when ei.peg_currency = 'USD' then ei.balance_native end) as balance_usd,
        ei.is_bridged,
        ei.is_treasury,
        ei.is_premint,
        ei.is_peg_stability,
        ei.is_wrap_mint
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
        max(token_symbol) as token_symbol,  -- tie-break across SCD2 token_symbol churn

        -- balance_usd carries the upstream peg_currency='USD'-gated fallback from
        -- stablecoin_balances (see comment there). SUMs are bare here.

        -- TOTAL — full universe; every holder counted (rename of prior _raw).
        sum(balance_usd)                                       as total_supply_usd,
        sum(balance_native)::float                                                       as total_supply_native,
        count(distinct address)                                                          as total_holders,

        -- BRIDGED — bridge + token_bridge_lock.
        sum(case when is_bridged then balance_usd else 0 end)                            as bridged_supply_usd,
        sum(case when is_bridged then balance_native else 0 end)::float                  as bridged_supply_native,
        count(distinct case when is_bridged then address end)                            as bridged_holders,

        -- TREASURY — treasury + token_issuer_held.
        sum(case when is_treasury then balance_usd else 0 end)                           as treasury_supply_usd,
        sum(case when is_treasury then balance_native else 0 end)::float                 as treasury_supply_native,
        count(distinct case when is_treasury then address end)                           as treasury_holders,

        -- PREMINT — premint + token_issuer_held.
        sum(case when is_premint then balance_usd else 0 end)                            as premint_supply_usd,
        sum(case when is_premint then balance_native else 0 end)::float                  as premint_supply_native,
        count(distinct case when is_premint then address end)                            as premint_holders,

        -- PEG_STABILITY — peg_stability_mechanism + token_issuer_held.
        -- Two-filter defense-in-depth excludes MakerDAO USDC PSM (collateral_circulating).
        sum(case when is_peg_stability then balance_usd else 0 end)                      as peg_stability_supply_usd,
        sum(case when is_peg_stability then balance_native else 0 end)::float            as peg_stability_supply_native,
        count(distinct case when is_peg_stability then address end)                      as peg_stability_holders,

        -- WRAP_MINT — wrapper + token_wrap_mint.
        sum(case when is_wrap_mint then balance_usd else 0 end)                          as wrap_mint_supply_usd,
        sum(case when is_wrap_mint then balance_native else 0 end)::float                as wrap_mint_supply_native,
        count(distinct case when is_wrap_mint then address end)                          as wrap_mint_holders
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

    total_supply_usd,
    total_supply_native,
    total_holders,
    bridged_supply_usd,
    bridged_supply_native,
    bridged_holders,
    treasury_supply_usd,
    treasury_supply_native,
    treasury_holders,
    premint_supply_usd,
    premint_supply_native,
    premint_holders,
    peg_stability_supply_usd,
    peg_stability_supply_native,
    peg_stability_holders,
    wrap_mint_supply_usd,
    wrap_mint_supply_native,
    wrap_mint_holders,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(total_supply_usd::varchar, '0'),
        coalesce(total_supply_native::varchar, '0'),
        coalesce(total_holders::varchar, '0'),
        coalesce(bridged_supply_usd::varchar, '0'),
        coalesce(bridged_supply_native::varchar, '0'),
        coalesce(bridged_holders::varchar, '0'),
        coalesce(treasury_supply_usd::varchar, '0'),
        coalesce(treasury_supply_native::varchar, '0'),
        coalesce(treasury_holders::varchar, '0'),
        coalesce(premint_supply_usd::varchar, '0'),
        coalesce(premint_supply_native::varchar, '0'),
        coalesce(premint_holders::varchar, '0'),
        coalesce(peg_stability_supply_usd::varchar, '0'),
        coalesce(peg_stability_supply_native::varchar, '0'),
        coalesce(peg_stability_holders::varchar, '0'),
        coalesce(wrap_mint_supply_usd::varchar, '0'),
        coalesce(wrap_mint_supply_native::varchar, '0'),
        coalesce(wrap_mint_holders::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_supply
