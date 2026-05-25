-- metric_hash_version: v1
-- depends_on: {{ ref('gold_protocol_contracts') }}
-- depends_on: {{ ref('gold_protocol_contracts_token_relationships') }}
-- depends_on: {{ ref('vw_evm_address_balances_enriched') }}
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

-- depends_on: {{ ref('gold_chains_metadata') }}
{# Per-chain supply_start_date anchors live on gold_chains_metadata.supply_start_date.
   See agg_daily_evm_token_supply for the full context. #}

{# --- Phase 2.2 chain-grain supply + holder cube ---
   Mirrors agg_daily_evm_token_supply at chain-only grain. Component classification
   is consumed from vw_evm_address_balances_enriched per the 2026-05-20 ADR (view-layer
   canonical home). See agg_daily_evm_token_supply header for the full pattern. #}

{{ config(
    alias="daily_supply_metrics_chain_asset_class",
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
            'supply_metrics_chain_asset_class',
            'GOLD.PROTOCOLS_METADATA.protocol_contracts',
            processed_chains=only_run_chains,
            enable_var='enable_stablecoin_detection'
        ),
        cleanup_orphan_stablecoin_contracts(
            consumer_model='supply_metrics_chain_asset_class',
            target_fqn='METRICS.EVM.daily_supply_metrics_chain_asset_class',
            processed_chains=only_run_chains,
            target_has_contract_address=false
        )
    ],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_evm_daily_metrics", false),
    on_schema_change="append_new_columns",
    database="METRICS",
    schema="EVM",
    group="metrics_evm",
    tags=["metrics", "stablecoin", "supply", "phase2", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Component classification consumed from vw_evm_address_balances_enriched per the
-- 2026-05-20 ADR (see agg_daily_evm_token_supply for full rationale + the view-layer
-- canonical home + the MakerDAO USDC PSM defense-in-depth case).
with enriched_intervals as (
    select
        ab.artemis_chain_id,
        ab.chain,
        ab.address,
        ab.contract_address,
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
    select
        ds.snapshot_date                            as block_date,
        ei.artemis_chain_id,
        ei.chain,
        ei.address,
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

        -- balance_usd carries the upstream peg_currency='USD'-gated fallback from
        -- stablecoin_balances (see comment there). SUMs are bare here.

        -- TOTAL — full universe; chain-grain dedup via COUNT(DISTINCT address).
        sum(balance_usd)                                       as total_supply_usd,
        count(distinct address)                                                          as total_holders,

        -- BRIDGED
        sum(case when is_bridged then balance_usd else 0 end)                            as bridged_supply_usd,
        count(distinct case when is_bridged then address end)                            as bridged_holders,

        -- TREASURY
        sum(case when is_treasury then balance_usd else 0 end)                           as treasury_supply_usd,
        count(distinct case when is_treasury then address end)                           as treasury_holders,

        -- PREMINT
        sum(case when is_premint then balance_usd else 0 end)                            as premint_supply_usd,
        count(distinct case when is_premint then address end)                            as premint_holders,

        -- PEG_STABILITY (defense-in-depth: MakerDAO USDC PSM stays in circulating)
        sum(case when is_peg_stability then balance_usd else 0 end)                      as peg_stability_supply_usd,
        count(distinct case when is_peg_stability then address end)                      as peg_stability_holders,

        -- WRAP_MINT
        sum(case when is_wrap_mint then balance_usd else 0 end)                          as wrap_mint_supply_usd,
        count(distinct case when is_wrap_mint then address end)                          as wrap_mint_holders
    from stablecoin_balances
    group by 1, 2, 3, 4
)

select
    block_date,
    artemis_chain_id,
    chain,
    token_asset_class,

    total_supply_usd,
    total_holders,
    bridged_supply_usd,
    bridged_holders,
    treasury_supply_usd,
    treasury_holders,
    premint_supply_usd,
    premint_holders,
    peg_stability_supply_usd,
    peg_stability_holders,
    wrap_mint_supply_usd,
    wrap_mint_holders,

    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(token_asset_class, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(total_supply_usd::varchar, '0'),
        coalesce(total_holders::varchar, '0'),
        coalesce(bridged_supply_usd::varchar, '0'),
        coalesce(bridged_holders::varchar, '0'),
        coalesce(treasury_supply_usd::varchar, '0'),
        coalesce(treasury_holders::varchar, '0'),
        coalesce(premint_supply_usd::varchar, '0'),
        coalesce(premint_holders::varchar, '0'),
        coalesce(peg_stability_supply_usd::varchar, '0'),
        coalesce(peg_stability_holders::varchar, '0'),
        coalesce(wrap_mint_supply_usd::varchar, '0'),
        coalesce(wrap_mint_holders::varchar, '0')
    )) as value_hash,

    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_supply
