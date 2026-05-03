-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set only_run_chains = var('only_run_chains', []) %}
{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{# --- Parity sibling of agg_daily_token_transfer_metrics ---
   Per the C-vs-B bifurcation framing in #4227 (decision doc) and the cube-view swap in
   #4236: production cubes read the NEW gold path (C, gold_coingecko_daily_token_observations)
   via vw_evm_token_transfers_labeled; parity cubes read the OLD gold path (B,
   daily_token_prices_by_chain) so legacy-comparison tests have a one-to-one nextgen mirror.
   The two cube families are not a reconciliation problem — they're two products serving two
   surfaces. Parity cubes exist to surface drift between nextgen production data and the legacy
   macro output where they should converge.

   This cube mirrors agg_daily_token_transfer_metrics's grain, hashes, and column shape exactly.
   Sole difference: the price feed comes from B (daily_token_prices_by_chain) instead of C. The
   `amount_usd` column is recomputed as `amount_native * b.price`; all other measures and dim
   joins flow through unchanged from vw_evm_token_transfers_labeled. Same detection bridge,
   same incremental shape, same chain-scope semantics.

   Parity cubes carry their own watermark in CORE.REGISTRY.metadata_recency under
   consumer_model='token_transfer_metrics_parity', independent of the production cube's
   watermark. Detection bridge is shared (`_sc_detected_contracts`) — both production and parity
   cubes need backfilling for the same contracts when the dim adds new stablecoin
   classifications.
#}
{% if is_incremental() and needs_model_build() %}
  {{ run_svm_stablecoin_detection(
      consumer_model='token_transfer_metrics_parity',
      bridge_table_name='_sc_detected_contracts',
      log_header='TOKEN TRANSFER METRICS PARITY'
  ) }}
{% endif %}

{{ config(
    alias="parity_daily_token_transfer_metrics",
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
    cluster_by=["block_date", "artemis_chain_id", "token_asset_class"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_4XL')],
    post_hook=[
        update_metadata_recency(
            'stablecoin_contracts',
            'token_transfer_metrics_parity',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='token_transfer_metrics_parity',
            target_fqn='CORE.METRICS.parity_daily_token_transfer_metrics',
            processed_chains=only_run_chains
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_transfer_metrics_parity", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics",
    tags=["metrics", "stablecoin", "phase1", "parity", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

with stablecoin_transfers as (
    select
        ttl.* exclude (amount_usd, price_usd),
        ttl.amount_native * b.price as amount_usd,
        b.price as price_usd
    from {{ ref("vw_evm_token_transfers_labeled") }} ttl
    left join {{ ref("daily_token_prices_by_chain") }} b
        on ttl.block_date = b.date
       and ttl.chain = b.chain
       and ttl.contract_address = b.contract_address
    where (
        {{ build_date_cte_filter(date_column='ttl.block_date', lookback_days=lookback_days) }}
        {% if is_incremental() -%}
        or ttl.contract_address in (select contract_address from _sc_detected_contracts)
        {%- endif %}
        {%- if fully_backfill_chains|length > 0 %}
        or {{ build_chain_in_clause(fully_backfill_chains, table_alias='ttl') }}
        {%- endif %}
    )
      and ttl.token_asset_class = 'stablecoin'
      {%- if only_run_chains|length > 0 %}
      and {{ build_chain_in_clause(only_run_chains, table_alias='ttl') }}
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

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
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
