-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins. #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# Auto-backfill new chains added to metrics_enabled_chains() since last run. #}
{{ apply_metrics_chain_presence_detection(only_run_chains, fully_backfill_chains) }}

{# --- chain × protocol grain (Phase 5 reshape; entity-family sibling of
       chain_protocol_transfer_type) ---
   Sibling of agg_daily_evm_transfer_metrics_chain_protocol_transfer_type (the renamed
   by_entity cube) — same shape minus labeled_transfer_type in grain. Aggregates the
   labeled view to (chain, protocol-entity) via gold_protocol_contracts.artemis_protocol_id.

   `_filtered` semantic (transfer_type COLLAPSED in GROUP BY — filter must be cube-baked):
   - amount_usd_legacy > 0 (mirrors legacy stablecoin_metrics_all.sql:16; COALESCE-to-1
     pricing per waterfall_stablecoin_prices.sql:39 `else 1` for stablecoin universe).
   - labeled_transfer_type NOT IN ('mint','burn') — same shape as chain-grain + chain×token
     siblings where transfer_type is collapsed.
   `_filtered` DAU = STRICT-A: mint/burn rows excluded entirely from DISTINCT count
   (legacy treats minters/burners as mechanical flow, not user activity).

   §1.4 detection bridge OMITTED — entity grain has no contract_address column on the
   target table. legacy_all_filter(use_bridge=false) matches chain-grain operational
   stance. 7-day lookback absorbs in-window asset_class reclassifications; older
   reclassifications require full-refresh (gated by
   allow_full_refresh_evm_daily_metrics).

   Native-denominated metrics OMITTED — chain × protocol grain aggregates across all of
   a protocol's contracts on a chain. Protocols span multiple denominations (Tether ships
   USDT + EURT + XAUT — USD, EUR, gold-ounces); summing native across them would mix
   denominations. Consumers needing native totals should query the chain × contract grain
   cube (agg_daily_evm_transfer_metrics_chain_contract) and post-aggregate per-token.

   SCD2 drift trade-off (same as chain_protocol_transfer_type sibling): artemis_protocol_id
   / protocol_code / protocol_name resolve via gold_protocol_contracts.is_current=TRUE at
   build time. A protocol rebrand re-attributes lookback-window rows; rows outside the
   lookback retain old attribution until full-refresh.

   chain included as denormalized companion to artemis_chain_id so
   build_chain_date_range_pred_filter's chain-IN partition-pruning AND clause can target
   per-chain backfill shards. Excluded from metric_hash (1-to-1 derivative of
   artemis_chain_id). #}

{{ config(
    alias="daily_transfer_metrics_chain_protocol",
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
            'transfer_metrics_chain_protocol',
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
    tags=["metrics", "stablecoin", "entity_grain", "phase5", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 5 reshape — new chain × protocol grain cube. WIDE-CUBE design — paired `_observed` +
-- `_filtered` columns for the 3 metrics targeted by QH comparison views (transfer_volume_usd,
-- transfer_count, unique_senders). Other measures stay bare at this grain; extend if
-- downstream demand emerges.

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

        -- _observed flavor: full universe. Mint/burn rows INCLUDED (transfer_type collapsed
        -- in this grain's GROUP BY). NULL amount_usd propagates (nextgen-honest pricing-gap).
        sum(ste.amount_usd)                                                                       as transfer_volume_usd_observed,
        count(*)                                                                                  as transfer_count_observed,
        count(distinct ste.transaction_hash)                                                      as unique_transactions,
        count(distinct ste.from_address)                                                          as unique_senders_observed,
        count(distinct ste.to_address)                                                            as unique_receivers,

        -- _filtered flavor: legacy `_all` filter set + mint/burn exclusion (chain × protocol
        -- grain — transfer_type is collapsed in GROUP BY, so consumers cannot filter mint/burn
        -- at query time. Same pattern as chain_contract + chain-grain siblings.)
        sum(case when ste.amount_usd_legacy > 0
                  and ste.labeled_transfer_type not in ('mint','burn')
                  then ste.amount_usd_legacy else 0 end)                                          as transfer_volume_usd_filtered,
        count(case when ste.amount_usd_legacy > 0
                    and ste.labeled_transfer_type not in ('mint','burn')
                    then 1 end)                                                                   as transfer_count_filtered,
        count(distinct case when ste.amount_usd_legacy > 0
                              and ste.labeled_transfer_type not in ('mint','burn')
                              then ste.from_address end)                                          as unique_senders_filtered,

        -- Supply-impact metrics: transfer_type predicate is the row selector; bare (no flavor pair).
        -- Native columns OMITTED at this grain — see header comment for the mixed-denomination rationale.
        sum(case when ste.is_supply_increase_mint then ste.amount_usd else 0 end)                  as mint_volume_usd,
        sum(case when ste.is_supply_decrease_burn then ste.amount_usd else 0 end)                  as burn_volume_usd,
        sum(case when ste.is_supply_increase_release then ste.amount_usd else 0 end)               as release_volume_usd,
        sum(case when ste.is_supply_decrease_deposit then ste.amount_usd else 0 end)               as deposit_volume_usd
    from stablecoin_transfers_enriched ste
    join contract_to_entity e
        on ste.artemis_chain_id = e.artemis_chain_id
       and lower(ste.contract_address) = e.contract_address
    group by 1, 2, 3, 4, 5, 6
)

select
    block_date,
    artemis_chain_id,
    chain,
    artemis_protocol_id,
    protocol_code,
    protocol_name,

    transfer_volume_usd_observed,
    transfer_count_observed,
    unique_transactions,
    unique_senders_observed,
    unique_receivers,

    transfer_volume_usd_filtered,
    transfer_count_filtered,
    unique_senders_filtered,

    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    -- Hash-key tuple: (block_date, artemis_chain_id, artemis_protocol_id).
    -- protocol_code / protocol_name excluded — SCD2 display columns per Bolton I6 (a protocol
    -- rebrand would otherwise generate a different hash and create a duplicate row).
    -- chain excluded — denormalized 1-to-1 from artemis_chain_id.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(artemis_protocol_id, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_observed::varchar, '0'),
        coalesce(transfer_count_observed::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_observed::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(transfer_volume_usd_filtered::varchar, '0'),
        coalesce(transfer_count_filtered::varchar, '0'),
        coalesce(unique_senders_filtered::varchar, '0'),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
