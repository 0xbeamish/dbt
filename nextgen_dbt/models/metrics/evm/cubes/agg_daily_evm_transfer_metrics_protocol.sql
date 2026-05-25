-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate — default to metrics_enabled_chains(); runtime var wins.
   Chain-presence detection OMITTED — target has no `chain` column (chainless
   cross-chain protocol rollup), so SELECT DISTINCT chain FROM {{ this }} would
   parse-fail. Source-CTE chain scope still respects only_run_chains via
   build_chain_in_clause on the labeled view's `chain` column. #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# --- Pure protocol grain (Phase 5 reshape; chainless cross-chain rollup) ---
   Cross-chain protocol-entity rollup over the labeled view. Aggregates all of
   a protocol's contracts across all in-scope chains. Sibling of
   agg_daily_evm_transfer_metrics_chain_protocol minus the `chain` dim
   (cross-chain collapse).

   `_scrubbed` semantic (transfer_type COLLAPSED — filter cube-baked):
   `amount_usd_legacy > 0 AND labeled_transfer_type NOT IN ('mint','burn')`.
   `_scrubbed` DAU = STRICT-A.

   §1.4 detection bridge OMITTED — entity grain has no contract_address column.
   legacy_all_filter(use_bridge=false).

   Native-denominated metrics OMITTED — pure protocol grain aggregates across
   contracts AND across chains. A protocol may ship the same token on multiple
   chains plus multiple token kinds (Tether → USDT on Ethereum/Arbitrum/Base +
   EURT + XAUT). Summing native across this would mix both denomination (USD vs
   EUR vs gold-oz) AND chain (no single "native" per protocol).

   Chainless DELETE pred — `build_chain_date_range_pred_filter(target_has_chain_column=false)`
   emits a date-only predicate (no chain OR / chain AND clauses). Partial-chain
   runs (only_run_chains restricted) produce INCOMPLETE cross-chain protocol
   rollups in the lookback window — the cube's invariant ("each row = one
   protocol's full activity across all in-scope chains for that date") only
   holds when ALL enabled chains' data is staged. Operators running with
   only_run_chains for a subset should expect partial-rollup output until a
   full-cross-chain run replaces the affected dates. Full-refresh is the safe
   re-mat path for cross-chain shape correction. #}

{{ config(
    alias="daily_transfer_metrics_protocol",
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
            end_date=backfill_end_date,
            target_has_chain_column=false
        )
    ],
    cluster_by=["block_date", "artemis_protocol_id"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'transfer_metrics_protocol',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_daily_metrics", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "entity_grain", "chainless", "phase5", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 5 reshape — new pure protocol grain cube (chainless cross-chain rollup).
-- WIDE-CUBE design — paired `_raw` + `_scrubbed` for transfer_volume_usd /
-- transfer_count / unique_senders.

-- Phase 1 enrichment via legacy_all_filter — entity grain, no contract_address in
-- target, so use_bridge=false.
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
        e.artemis_protocol_id,
        max(e.protocol_code) as protocol_code,
        max(e.protocol_name) as protocol_name,

        -- _raw flavor: full universe. Cross-chain SUM across all the protocol's
        -- contracts. Mint/burn rows INCLUDED at this collapsed grain.
        sum(ste.amount_usd)                                                                       as transfer_volume_usd_raw,
        count(*)                                                                                  as transfer_count_raw,
        count(distinct ste.transaction_hash)                                                      as unique_transactions,
        count(distinct ste.from_address)                                                          as unique_senders_raw,
        count(distinct ste.to_address)                                                            as unique_receivers,

        -- _scrubbed flavor: legacy `_all` filter + mint/burn carve-out (transfer_type
        -- collapsed, mint/burn baked).
        sum(case when ste.amount_usd_legacy > 0
                  and ste.labeled_transfer_type not in ('mint','burn')
                  then ste.amount_usd_legacy else 0 end)                                          as transfer_volume_usd_scrubbed,
        count(case when ste.amount_usd_legacy > 0
                    and ste.labeled_transfer_type not in ('mint','burn')
                    then 1 end)                                                                   as transfer_count_scrubbed,
        count(distinct case when ste.amount_usd_legacy > 0
                              and ste.labeled_transfer_type not in ('mint','burn')
                              then ste.from_address end)                                          as unique_senders_scrubbed,

        -- Supply-impact metrics: transfer_type predicate selects rows; bare (no flavor pair).
        -- USD-only at cross-chain grain.
        sum(case when ste.is_supply_increase_mint then ste.amount_usd else 0 end)                  as mint_volume_usd,
        sum(case when ste.is_supply_decrease_burn then ste.amount_usd else 0 end)                  as burn_volume_usd,
        sum(case when ste.is_supply_increase_release then ste.amount_usd else 0 end)               as release_volume_usd,
        sum(case when ste.is_supply_decrease_deposit then ste.amount_usd else 0 end)               as deposit_volume_usd
    from stablecoin_transfers_enriched ste
    join contract_to_entity e
        on ste.artemis_chain_id = e.artemis_chain_id
       and lower(ste.contract_address) = e.contract_address
    group by 1, 2
)

select
    block_date,
    artemis_protocol_id,
    protocol_code,
    protocol_name,

    transfer_volume_usd_raw,
    transfer_count_raw,
    unique_transactions,
    unique_senders_raw,
    unique_receivers,

    transfer_volume_usd_scrubbed,
    transfer_count_scrubbed,
    unique_senders_scrubbed,

    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    -- Hash-key tuple: (block_date, artemis_protocol_id). protocol_code / protocol_name
    -- excluded — SCD2 display per Bolton I6.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_protocol_id, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd_raw::varchar, '0'),
        coalesce(transfer_count_raw::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders_raw::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(transfer_volume_usd_scrubbed::varchar, '0'),
        coalesce(transfer_count_scrubbed::varchar, '0'),
        coalesce(unique_senders_scrubbed::varchar, '0'),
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
