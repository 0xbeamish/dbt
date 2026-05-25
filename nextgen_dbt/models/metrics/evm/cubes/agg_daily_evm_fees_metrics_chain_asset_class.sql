-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Lifecycle parity with native_transfers_enabled_chains; remove macro once all chains validate. #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{# --- Phase 1.4 detection bridge: OMITTED at chain-grain ---
   The §1.4 bridge widens the DELETE predicate via dbt_internal_dest.contract_address IN (...)
   so contracts newly classified as stablecoin can have their historical rows surgically
   re-replaced. Chain-grain cubes have NO contract_address in their target schema (the cube
   aggregates fees across all stablecoin contracts on a chain), so the bridge's DELETE pred
   would parse-fail at MERGE time. The bridge plumbing is therefore omitted entirely:

     - No execute-block run_stablecoin_detection() call.
     - No CTE bridge OR clause (`OR contract_address IN (SELECT ... FROM bridge)`).
     - No bridge-aware pred filter — uses bare build_chain_date_range_pred_filter.

   Same operational stance as agg_daily_evm_token_metrics_chain (§1.3) — read that model's header
   comment for the full rationale. Reclassification semantics:
     - The 7-day lookback window catches recently-reclassified contracts via the standard
       CTE date filter (newly-stablecoin contracts active in the last 7 days fold into the
       chain aggregate naturally on the next incremental).
     - For older reclassifications (>7 days), chain-grain cubes require a full-refresh
       (allow_full_refresh_token_fees=true) — same operational stance as the
       Phase 3+ cheat-filter-removal rollout (see plan §"Expansion path").

   The post_hook update_metadata_recency is RETAINED (and the sibling watermark row in
   int_metadata_recency stays) for non-bridge run-health observability — operators tracking
   "when did this cube last successfully complete" still need the registry signal.
   consumer_model='token_fees' is a sibling watermark to 'token_supply' /
   'token_metrics_chain' / etc. in CORE.REGISTRY.metadata_recency. #}

{{ config(
    alias="daily_fees_metrics_chain_asset_class",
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
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'fees_metrics_chain_asset_class',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    full_refresh=var("allow_full_refresh_evm_daily_metrics", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "fees", "phase2", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 2.3 of metrics-mart v1 per documentation/plans/2026-04-22-metrics-mart-v1.md §2.3.
-- Agnostic-family fees cube with v1 cheat filter scoping to stablecoin transactions.
--
-- Source semantics: gas fees are an attribute of the WHOLE transaction, not per-token.
-- The cheat filter therefore cannot be applied as a column predicate on the transactions
-- view (no token_asset_class on tx-level rows — gas is paid in the chain's native token,
-- which is independent of which token contracts the tx interacted with). Instead, the
-- v1 stablecoin scope is realized via an INNER JOIN against the deduped set of
-- transaction_hash values that produced at least one stablecoin token transfer on
-- (block_date, artemis_chain_id). When Phase 3+ drops the cheat filter, this same shape
-- generalizes by widening the right-hand WHERE clause to additional asset classes
-- (per-token attribution at chain-grain remains a known gap — see plan §Known v1 gaps
-- item 11 / Joanna N4; that's a separate post-v1 cube, not a §2.3 in-scope concern).
--
-- Per-tx dedup discipline (§2.3 / legacy parity): a single transaction can carry many
-- stablecoin transfers (e.g., 1inch routing through USDT → USDC → DAI legs). Without
-- DISTINCT on transaction_hash, the INNER JOIN fans the tx-level gas_usd / tx_fee row
-- out N times, multiplying SUM/AVG/MEDIAN by N. The legacy stablecoin_fees(chain) macro
-- (macros/stablecoins/stablecoin_fees.sql) hand-builds the same `deduped_stablecoin_txs`
-- CTE; this cube preserves that contract.
--
-- Distinct-count discipline note: this cube has no count(distinct *) metrics, so the
-- §A5 "fresh recomputation at cube grain" rule does not directly apply. The discipline
-- nevertheless surfaces in the dedup CTE: tx_hash uniqueness is the join key, and a
-- silent fan-out would corrupt SUM/AVG/MEDIAN — same family of bug §A5 guards against.

with stablecoin_tx_hashes as (
    select distinct
        block_date,
        artemis_chain_id,
        chain,
        transaction_hash,
        token_asset_class
    from {{ ref("vw_evm_token_transfers_labeled") }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        -- Path A: fully_backfill_chains OR widening (synthesis §B1, Chris ratify msg 902).
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    )
      and token_asset_class = 'stablecoin'  -- v1 cheat filter; Phase 3+ drops via §"Expansion path"
      {%- if only_run_chains|length > 0 %}
      -- Path A: only_run_chains AND-wrap restricts the tx-hash universe to the named chains.
      and {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
),

stablecoin_transactions as (
    select
        t.block_date,
        t.artemis_chain_id,
        t.chain,
        st.token_asset_class,
        t.gas_usd,
        t.tx_fee
    from {{ ref("vw_evm_transactions_labeled") }} t
    inner join stablecoin_tx_hashes st
        on t.transaction_hash = st.transaction_hash
        and t.artemis_chain_id = st.artemis_chain_id
        and t.block_date = st.block_date
    where (
        {# Qualify with `t.` — both joined sources expose block_date, so an unaliased
           reference here is ambiguous in Snowflake. #}
        {{ build_date_cte_filter(date_column='t.block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        -- Path A: fully_backfill_chains OR widening (synthesis §B1, Chris ratify msg 902).
        or {{ build_chain_in_clause(fully_backfill_chains, table_alias='t') }}
        {%- endif %}
    )
    {%- if only_run_chains|length > 0 %}
    -- Path A: only_run_chains AND-wrap on the transactions side (also enforced via JOIN
    -- to the chain-scoped tx-hashes CTE — belt-and-suspenders for partition pruning on
    -- the transactions view's clustering key).
    and {{ build_chain_in_clause(only_run_chains, table_alias='t') }}
    {%- endif %}
),

daily_fees as (
    select
        block_date,
        artemis_chain_id,
        chain,
        token_asset_class,

        -- gas_usd is FLOAT (tx_fee * native_token_price_usd from enriched view); SUM/AVG/MEDIAN
        -- preserve FLOAT and match schema.yml data_type=float. tx_fee is in chain-native gas
        -- token units (ETH on Ethereum, MATIC on Polygon, etc.) — sums are denomination-pure
        -- because each chain pays gas in exactly one native token (chain-grain isolates that).
        sum(gas_usd) as fees_usd,
        sum(tx_fee)::float as fees_native,
        avg(gas_usd) as avg_fee_usd,
        avg(tx_fee)::float as avg_fee_native,
        median(gas_usd) as median_fee_usd,
        median(tx_fee)::float as median_fee_native
    from stablecoin_transactions
    group by 1, 2, 3, 4
)

select
    block_date,
    artemis_chain_id,
    chain,
    token_asset_class,

    fees_usd,
    fees_native,
    avg_fee_usd,
    avg_fee_native,
    median_fee_usd,
    median_fee_native,

    -- Hash-key tuple: (block_date, artemis_chain_id, token_asset_class) per plan §2.3 + Bolton I6.
    -- token_asset_class IS in the hash — the genuine grain discriminator when Phase 3+ drops
    -- the cheat filter. block_date is to_char-normalized to immunize the hash against
    -- session-level DATE_OUTPUT_FORMAT drift (Peter B1 ratified pattern from §1.1).
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(fees_usd::varchar, '0'),
        coalesce(fees_native::varchar, '0'),
        coalesce(avg_fee_usd::varchar, '0'),
        coalesce(avg_fee_native::varchar, '0'),
        coalesce(median_fee_usd::varchar, '0'),
        coalesce(median_fee_native::varchar, '0')
    )) as value_hash,

    -- Freshness columns per plan §1.6 (populated via SELECT, not Snowflake column DEFAULT —
    -- dbt delete+insert provides every column from staging).
    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_fees
