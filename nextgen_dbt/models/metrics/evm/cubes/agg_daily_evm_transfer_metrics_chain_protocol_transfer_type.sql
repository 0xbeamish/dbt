-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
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

{# --- Phase 1.10 entity-grain spatial rollup (Joanna B1 closure) ---
   Aggregates upstream labeled view up to (chain, protocol-entity, transfer_type) via
   gold_protocol_contracts.artemis_protocol_id. Source for the §2.5 EZ_*_METRICS
   generator per §A3 ratification 2026-04-23 (Option 1) — no dim_entity_to_contracts
   seed required, the join rides gold_protocol_contracts directly.

   POST-2026-05-20 SHAPE (Phase 3 of 4-PR flavor-pair initiative). The cube previously
   read additive metrics from agg_daily_evm_token_transfer_metrics and recomputed
   distinct counts from vw_evm_token_transfers_labeled in a separate CTE. That dual-source
   pattern is replaced with a single legacy_all_filter pass over the labeled view: the
   SSOT cube no longer exposes bare `transfer_volume_usd` / `transfer_count` columns
   (only `_observed` + `_filtered`), so re-routing through legacy_all_filter at this grain
   eliminates the by_entity-SSOT shape coupling. Costs are equivalent (one stablecoin-
   scoped scan of the labeled view, single GROUP BY pass) — chain-grain sibling
   uses the same shape.

   §1.4 detection bridge OMITTED — entity grain has no contract_address column on the
   target table, so a contract-flavored DELETE pred would parse-fail at MERGE time.
   `legacy_all_filter(use_bridge=false)` matches chain-grain operational stance. The
   7-day lookback absorbs in-window asset_class reclassifications; older
   reclassifications require full-refresh (gated by
   allow_full_refresh_token_metrics_by_entity).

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
    alias="daily_transfer_metrics_chain_protocol_transfer_type",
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
            'transfer_metrics_chain_protocol_transfer_type',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_daily_metrics", false),
    on_schema_change="fail",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "entity_grain", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 1.10 + Phase 3 of 4-PR flavor-pair initiative (ratified 2026-05-20).
-- WIDE-CUBE design — emits paired `_observed` + `_filtered` columns for the 3 metrics
-- targeted by QH by_entity comparison views (transfer_volume_usd, transfer_count,
-- unique_senders). Other measures stay bare at this grain; extend if downstream demand
-- emerges.
--
-- Entity grain (labeled_transfer_type IS IN grain) — `_filtered` filter is JUST
-- `amount_usd_legacy > 0` (mirrors SSOT agg_daily_evm_token_transfer_metrics pattern).
-- No mint/burn carve-out is required at this grain because labeled_transfer_type stays
-- in GROUP BY; consumers filter mint/burn at query time. Differs from chain-grain +
-- chain×token-grain where labeled_transfer_type is COLLAPSED and the carve-out must be
-- baked into the CASE-WHEN.

-- Phase 1 enrichment via legacy_all_filter — entity grain has no contract_address in
-- target schema, so use_bridge=false (chain-grain operational stance).
{{ legacy_all_filter(
    source_ref=ref('vw_evm_token_transfers_labeled'),
    source_alias='ttl',
    lookback_days=lookback_days,
    fully_backfill_chains=fully_backfill_chains,
    only_run_chains=only_run_chains,
    use_bridge=false
) }}

contract_to_entity as (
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

daily_metrics as (
    select
        ste.block_date,
        ste.artemis_chain_id,
        ste.chain,
        e.artemis_protocol_id,
        e.protocol_code,
        e.protocol_name,
        ste.labeled_transfer_type,

        -- _observed flavor: full universe. NULL amount_usd propagates (nextgen-honest pricing-gap).
        sum(ste.amount_usd)                                                                       as transfer_volume_usd_observed,
        sum(ste.amount_native)::float                                                             as transfer_volume_native,
        count(*)                                                                                  as transfer_count_observed,
        count(distinct ste.transaction_hash)                                                      as unique_transactions,
        count(distinct ste.from_address)                                                          as unique_senders_observed,
        count(distinct ste.to_address)                                                            as unique_receivers,

        -- _filtered flavor: legacy `_all` filter set baked in via CASE-WHEN. At by_entity grain
        -- labeled_transfer_type stays in GROUP BY — no mint/burn carve-out needed. Mirrors
        -- agg_daily_evm_token_transfer_metrics SSOT pattern at the same shape.
        sum(case when ste.amount_usd_legacy > 0 then ste.amount_usd_legacy else 0 end)             as transfer_volume_usd_filtered,
        count(case when ste.amount_usd_legacy > 0 then 1 end)                                      as transfer_count_filtered,
        count(distinct case when ste.amount_usd_legacy > 0 then ste.from_address end)              as unique_senders_filtered,

        -- Supply-impact metrics: transfer_type predicate is itself the row selector; bare
        -- (no flavor pair) — no current QH by_entity comparison consumer.
        sum(case when ste.is_supply_increase_mint then ste.amount_usd else 0 end)                  as mint_volume_usd,
        sum(case when ste.is_supply_increase_mint then ste.amount_native else 0 end)::float        as mint_volume_native,
        sum(case when ste.is_supply_decrease_burn then ste.amount_usd else 0 end)                  as burn_volume_usd,
        sum(case when ste.is_supply_decrease_burn then ste.amount_native else 0 end)::float        as burn_volume_native,
        sum(case when ste.is_supply_increase_release then ste.amount_usd else 0 end)               as release_volume_usd,
        sum(case when ste.is_supply_increase_release then ste.amount_native else 0 end)::float     as release_volume_native,
        sum(case when ste.is_supply_decrease_deposit then ste.amount_usd else 0 end)               as deposit_volume_usd,
        sum(case when ste.is_supply_decrease_deposit then ste.amount_native else 0 end)::float     as deposit_volume_native
    from stablecoin_transfers_enriched ste
    join contract_to_entity e
        on ste.artemis_chain_id = e.artemis_chain_id
       and lower(ste.contract_address) = e.contract_address
    group by 1, 2, 3, 4, 5, 6, 7
)

select
    block_date,
    artemis_chain_id,
    chain,
    artemis_protocol_id,
    protocol_code,
    protocol_name,
    labeled_transfer_type,

    transfer_volume_usd_observed,
    transfer_volume_native,
    transfer_count_observed,
    unique_transactions,
    unique_senders_observed,
    unique_receivers,

    transfer_volume_usd_filtered,
    transfer_count_filtered,
    unique_senders_filtered,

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
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_volume_native::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_senders_filtered::varchar, '0'),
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
from daily_metrics
