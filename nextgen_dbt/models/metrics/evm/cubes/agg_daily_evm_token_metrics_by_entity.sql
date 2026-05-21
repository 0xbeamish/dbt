-- metric_hash_version: v1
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

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{# --- Phase 1.10 entity-grain spatial rollup (Joanna B1 closure) ---
   Aggregates the contract-grain cube (§1.1) up to (chain, protocol-entity, transfer_type)
   via gold_protocol_contracts.artemis_protocol_id. Source for the §2.5 EZ_*_METRICS
   generator per §A3 ratification 2026-04-23 (Option 1) — no dim_entity_to_contracts seed
   required, the join rides gold_protocol_contracts directly.

   Additive metrics SUM from the daily contract-grain sibling. Distinct-counts
   (unique_senders / unique_receivers / unique_transactions) recompute fresh against
   vw_evm_token_transfers_labeled at the entity grain per §A5 (DIRECT, not derivation) —
   SUM-from-contract-grain would double-count a wallet (or transaction) active in multiple
   contracts under the same entity (e.g. a wallet holding both USDC and USDP, both under
   'circle'; or a single transaction transferring both in one batch). unique_transactions
   was rerouted onto the §A5 path post-rollout per #4004 — it had retained the SUM path
   because txn_hash distinct counts compose additively across DAYS but NOT across
   sibling-contract rows on the same day at this grain.

   §1.4 detection bridge OMITTED — entity grain has no contract_address column on the
   target table, so a contract-flavored DELETE pred would parse-fail. The 7-day lookback
   absorbs in-window asset_class reclassifications; older reclassifications follow the
   chain-grain operational stance — full-refresh required, gated by
   allow_full_refresh_token_metrics_by_entity. Bridge plumbing dropped per PR 1.3 lesson.

   SCD2 drift trade-off (documented at schema.yml description level too): artemis_protocol_id
   / protocol_code / protocol_name resolve via gold_protocol_contracts.is_current=TRUE at
   build time. A protocol rebrand (e.g. tether → tether_international) re-attributes
   lookback-window rows under the new entity at the next incremental; rows outside the
   lookback retain old attribution until full-refresh. Audit-critical point-in-time queries
   should use as-of-date variants when those ship (Phase 3).

   chain column included as denormalized companion to artemis_chain_id so
   build_chain_date_range_pred_filter's chain-IN partition-pruning AND clause can target
   per-chain backfill shards (matches §1.3 chain-grain + §1.9 rollup convention). Excluded
   from metric_hash since it's a 1-to-1 derivative of artemis_chain_id.

   See documentation/plans/2026-04-22-metrics-mart-v1.md §1.10 for the cube spec, §A3 for
   the source-table ratification, §A5 for the DIRECT-from-labeled-view rationale. #}

{{ config(
    alias="daily_token_metrics_by_entity",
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
            'token_metrics_by_entity',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_metrics_by_entity", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "entity_grain", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- depends_on: {{ ref('agg_daily_evm_token_transfer_metrics') }}
-- depends_on: {{ ref('vw_evm_token_transfers_labeled') }}

with contract_to_entity as (
    select
        artemis_chain_id,
        lower(contract_address) as contract_address,
        artemis_protocol_id,
        protocol_code,
        protocol_name
    from {{ ref('gold_protocol_contracts') }}
    where is_current = true
      and asset_class = 'stablecoin'
      and artemis_protocol_id is not null
),

additive as (
    select
        c.block_date,
        c.artemis_chain_id,
        c.chain,
        e.artemis_protocol_id,
        e.protocol_code,
        e.protocol_name,
        c.labeled_transfer_type,

        sum(c.transfer_volume_usd) as transfer_volume_usd,
        sum(c.transfer_volume_native)::float as transfer_volume_native,
        sum(c.transfer_count) as transfer_count,
        -- unique_transactions intentionally NOT summed from contract grain — see fresh_dau (§A5, #4004).
        sum(c.mint_volume_usd) as mint_volume_usd,
        sum(c.mint_volume_native)::float as mint_volume_native,
        sum(c.burn_volume_usd) as burn_volume_usd,
        sum(c.burn_volume_native)::float as burn_volume_native,
        sum(c.release_volume_usd) as release_volume_usd,
        sum(c.release_volume_native)::float as release_volume_native,
        sum(c.deposit_volume_usd) as deposit_volume_usd,
        sum(c.deposit_volume_native)::float as deposit_volume_native
    from {{ ref('agg_daily_evm_token_transfer_metrics') }} c
    join contract_to_entity e
        on c.artemis_chain_id = e.artemis_chain_id
       and lower(c.contract_address) = e.contract_address
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {%- if fully_backfill_chains|length > 0 %}
        -- Path A: fully_backfill_chains OR widening (synthesis §B1, Chris ratify msg 902).
        or {{ build_chain_in_clause(fully_backfill_chains, table_alias='c') }}
        {%- endif %}
    )
    {%- if only_run_chains|length > 0 %}
    -- Path A: only_run_chains AND-wrap restricts the additive read to the named chains.
    -- Mirrors fresh_dau below — both source CTEs see the same chain scope.
    and {{ build_chain_in_clause(only_run_chains, table_alias='c') }}
    {%- endif %}
    group by 1, 2, 3, 4, 5, 6, 7
),

fresh_dau as (
    -- DIRECT from labeled view per §A5 (ratified 2026-04-23 11:17 UTC). Distinct counts
    -- must be recomputed at the entity grain — SUM(unique_senders) from the contract-grain
    -- sibling would double-count wallets active in multiple contracts under the same entity
    -- (e.g. a wallet holding both USDC and USDP under 'circle'). unique_transactions was
    -- rerouted onto this same DIRECT path per #4004 — a single transaction touching multiple
    -- contracts under the same entity (one ABI call moving USDC + USDP) gets SUM-double-counted
    -- when composed from contract grain.
    select
        tt.block_date,
        tt.artemis_chain_id,
        e.artemis_protocol_id,
        tt.labeled_transfer_type,

        count(distinct tt.from_address) as unique_senders,
        count(distinct tt.to_address) as unique_receivers,
        count(distinct tt.transaction_hash) as unique_transactions
    from {{ ref('vw_evm_token_transfers_labeled') }} tt
    join contract_to_entity e
        on tt.artemis_chain_id = e.artemis_chain_id
       and lower(tt.contract_address) = e.contract_address
    where tt.token_asset_class = 'stablecoin'
      and (
          {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
          {%- if fully_backfill_chains|length > 0 %}
          -- Path A: fully_backfill_chains OR widening (synthesis §B1, Chris ratify msg 902).
          or {{ build_chain_in_clause(fully_backfill_chains, table_alias='tt') }}
          {%- endif %}
      )
      {%- if only_run_chains|length > 0 %}
      -- Path A: only_run_chains AND-wrap restricts fresh_dau staging — mirrors additive above.
      and {{ build_chain_in_clause(only_run_chains, table_alias='tt') }}
      {%- endif %}
    group by 1, 2, 3, 4
),

joined as (
    select
        a.block_date,
        a.artemis_chain_id,
        a.chain,
        a.artemis_protocol_id,
        a.protocol_code,
        a.protocol_name,
        a.labeled_transfer_type,

        a.transfer_volume_usd,
        a.transfer_volume_native,
        a.transfer_count,
        f.unique_transactions,
        f.unique_senders,
        f.unique_receivers,
        a.mint_volume_usd,
        a.mint_volume_native,
        a.burn_volume_usd,
        a.burn_volume_native,
        a.release_volume_usd,
        a.release_volume_native,
        a.deposit_volume_usd,
        a.deposit_volume_native
    from additive a
    left join fresh_dau f
        on a.block_date = f.block_date
       and a.artemis_chain_id = f.artemis_chain_id
       and a.artemis_protocol_id = f.artemis_protocol_id
       and a.labeled_transfer_type = f.labeled_transfer_type
)

select
    block_date,
    artemis_chain_id,
    chain,
    artemis_protocol_id,
    protocol_code,
    protocol_name,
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

    -- Hash-key tuple: (block_date, artemis_chain_id, artemis_protocol_id, labeled_transfer_type).
    -- protocol_code / protocol_name excluded — SCD2 display columns per Bolton I6 (a protocol
    -- rebrand would otherwise generate a different hash and create a duplicate row).
    -- chain excluded — denormalized 1-to-1 from artemis_chain_id.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(artemis_protocol_id, ''),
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
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from joined
