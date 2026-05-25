-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}

{# Rollout gate. Chain-presence detection OMITTED (chainless target — same as
   sibling agg_daily_evm_transfer_metrics_protocol). #}
{%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
{%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
{%- if only_run_chains | length == 0 -%}
    {%- set only_run_chains = metrics_enabled_chains() -%}
{%- endif -%}

{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# --- Protocol × transfer-type grain (Phase 5 reshape; chainless nextgen-only) ---
   Cross-chain protocol-entity rollup with labeled_transfer_type IN grain. Sibling
   of agg_daily_evm_transfer_metrics_protocol with transfer_type added.

   No legacy mirror — entity grain at this transfer-type cut is a nextgen-native
   shape. Useful for "per-entity per-transfer-type cross-chain" queries (e.g.,
   Tether's global p2p activity, Circle's global mint volume).

   `_scrubbed` semantic (transfer_type IS in grain — consumer filters at query time):
   `amount_usd_legacy > 0` ONLY. No mint/burn carve-out — labeled_transfer_type
   stays in GROUP BY, consumers filter mint/burn at query time. Mirrors SSOT
   agg_daily_evm_transfer_metrics_chain_contract_transfer_type pattern.

   §1.4 detection bridge OMITTED (entity grain, no contract_address in target,
   legacy_all_filter(use_bridge=false)). Native columns OMITTED (cross-chain +
   cross-token denomination mix — see sibling protocol cube header).

   Chainless DELETE pred — `build_chain_date_range_pred_filter(target_has_chain_column=false)`
   emits date-only predicate. Partial-chain runs produce INCOMPLETE cross-chain
   rollups in lookback; same operational stance as the sibling protocol cube. #}

{{ config(
    alias="daily_transfer_metrics_protocol_transfer_type",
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
            'transfer_metrics_protocol_transfer_type',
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

-- Phase 5 reshape — new protocol × transfer-type chainless cube (nextgen-only;
-- no legacy mirror). WIDE-CUBE design — paired `_raw` + `_scrubbed`.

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
        ste.labeled_transfer_type,

        -- _raw flavor: full universe.
        sum(ste.amount_usd)                                                                       as transfer_volume_usd_raw,
        count(*)                                                                                  as transfer_count_raw,
        count(distinct ste.transaction_hash)                                                      as unique_transactions,
        count(distinct ste.from_address)                                                          as unique_senders_raw,
        count(distinct ste.to_address)                                                            as unique_receivers,

        -- _scrubbed flavor: legacy `_all` filter ONLY (no mint/burn carve-out —
        -- transfer_type IS in grain; consumer filters mint/burn at query time).
        sum(case when ste.amount_usd_legacy > 0 then ste.amount_usd_legacy else 0 end)             as transfer_volume_usd_scrubbed,
        count(case when ste.amount_usd_legacy > 0 then 1 end)                                      as transfer_count_scrubbed,
        count(distinct case when ste.amount_usd_legacy > 0 then ste.from_address end)              as unique_senders_scrubbed,

        sum(case when ste.is_supply_increase_mint then ste.amount_usd else 0 end)                  as mint_volume_usd,
        sum(case when ste.is_supply_decrease_burn then ste.amount_usd else 0 end)                  as burn_volume_usd,
        sum(case when ste.is_supply_increase_release then ste.amount_usd else 0 end)               as release_volume_usd,
        sum(case when ste.is_supply_decrease_deposit then ste.amount_usd else 0 end)               as deposit_volume_usd
    from stablecoin_transfers_enriched ste
    join contract_to_entity e
        on ste.artemis_chain_id = e.artemis_chain_id
       and lower(ste.contract_address) = e.contract_address
    group by 1, 2, 5
)

select
    block_date,
    artemis_protocol_id,
    protocol_code,
    protocol_name,
    labeled_transfer_type,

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

    -- Hash-key tuple: (block_date, artemis_protocol_id, labeled_transfer_type).
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_protocol_id, ''),
        coalesce(labeled_transfer_type, '')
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
