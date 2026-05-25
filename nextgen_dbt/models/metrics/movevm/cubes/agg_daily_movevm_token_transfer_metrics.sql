-- metric_hash_version: v1
{# MoveVM per-VM token-transfer cube — mirrors agg_daily_evm_token_transfer_metrics (EVM)
   and agg_daily_svm_token_transfer_metrics (SVM) for MoveVM (Aptos today; Sui will
   join the family via movevm_chains_config()).

   Same column shape and aggregation semantics as the EVM/SVM cubes; separate output table.

   Source view differs (vw_movevm_stablecoin_token_transfers_labeled instead of vw_evm_*).
   MoveVM labeled view exposes: amount_native, amount_usd, transaction_hash,
   from_address, to_address, contract_address, token_symbol, token_asset_class,
   labeled_transfer_type, is_supply_increase_mint, is_supply_decrease_burn.

   Release/deposit supply flags do not exist on MoveVM (no treasury/bridge
   protocol_contracts classification yet). The release/deposit volume columns
   are emitted as 0 to preserve schema parity with the EVM cube.

   MACRO REUSE: run_stablecoin_detection is VM-agnostic by design — the
   stablecoin filter (asset_class='stablecoin' AND is_current=true) on
   gold_protocol_contracts is identical across VMs. Reusing here to avoid
   duplication; matches the EVM cube's reuse precedent.

   WAREHOUSE: NEXTGEN_MOVEVM_LARGE (incremental) / NEXTGEN_MOVEVM_2XL
   (full-refresh) — provisioned 2026-04-29 alongside the SVM tier ladder.
   Matches sister non-EVM cubes (NearVM/TVM/XRPL/Stellar all use
   NEXTGEN_<CHAIN>_LARGE / NEXTGEN_<CHAIN>_2XL).
#}
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') %}
{% do validate_chain_names(fully_backfill_chains, 'fully_backfill_chains') %}
{% set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') %}
{% do validate_chain_names(only_run_chains, 'only_run_chains') %}
{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{% if is_incremental() and needs_model_build() %}
  {{ run_stablecoin_detection(
      consumer_model='movevm_token_transfer_metrics',
      bridge_table_name='_sc_movevm_detected_contracts',
      log_header='MOVEVM TOKEN TRANSFER METRICS'
  ) }}
{% endif %}

{{ config(
    alias="daily_token_transfer_metrics",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_stablecoin_contract_date_pred_filter(
            lookback_days,
            '_sc_movevm_detected_contracts',
            fully_backfill_chains=fully_backfill_chains,
            only_run_chains=only_run_chains,
            start_date=backfill_start_date,
            end_date=backfill_end_date
        )
    ],
    cluster_by=["block_date", "artemis_chain_id", "token_asset_class"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_MOVEVM_LARGE', 'NEXTGEN_MOVEVM_2XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'movevm_token_transfer_metrics',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        )
    ],
    snowflake_warehouse='NEXTGEN_MOVEVM_LARGE',
    full_refresh=var("allow_full_refresh_token_transfer_metrics", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="MOVEVM",
    group="metrics_movevm",
    tags=["metrics", "stablecoin", "phase1", "movevm", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

with stablecoin_transfers as (
    select *
    from {{ ref("vw_movevm_stablecoin_token_transfers_labeled") }}
    where (
        {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        {% if is_incremental() -%}
        or contract_address in (select contract_address from _sc_movevm_detected_contracts)
        {%- endif %}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains) }}
        {%- endif %}
    )
      and token_asset_class = 'stablecoin'
      {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains) }}
      {%- endif %}
),

daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        sum(amount_usd) as transfer_volume_usd,
        sum(amount_native)::float as transfer_volume_native,
        count(*) as transfer_count,
        count(distinct transaction_hash) as unique_transactions,
        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers,

        sum(case when is_supply_increase_mint then amount_usd else 0 end) as mint_volume_usd,
        sum(case when is_supply_increase_mint then amount_native else 0 end)::float as mint_volume_native,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end) as burn_volume_usd,
        sum(case when is_supply_decrease_burn then amount_native else 0 end)::float as burn_volume_native,
        {# Reserve-flag wiring: enriched view computes is_supply_increase_release /
           is_supply_decrease_deposit via the pc_from / pc_to joins on
           gold_protocol_contracts. Today MoveVM has no treasury/bridge contract_type
           rows in the dim, so the flags are universally false → these aggregates
           are 0. Once treasury/bridge addresses are seeded, the cube starts
           emitting non-zero release/deposit volumes automatically — no code change
           needed. Pattern matches the EVM cube. #}
        sum(case when is_supply_increase_release then amount_usd else 0 end) as release_volume_usd,
        sum(case when is_supply_increase_release then amount_native else 0 end)::float as release_volume_native,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end) as deposit_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_native else 0 end)::float as deposit_volume_native
    from stablecoin_transfers
    group by 1, 2, 3, 4, 5, 6, 7
)

select
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    token_asset_class,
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

    {# metric_hash: NO lower() on contract_address. MoveVM 0x-prefixed 64-hex
       is technically hex-canonical (lower() would be a no-op on canonicalized
       form), but per handoff guidance we preserve source casing to avoid
       assuming canonical normalization across upstream variants. #}
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(contract_address, ''),
        coalesce(token_asset_class, ''),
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
from daily_metrics
