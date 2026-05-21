-- depends_on {{ ref("fact_near_transactions_v2") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="NEAR",
        database="near",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as ({{ get_fundamental_data_for_chain("near", "v2") }}),
    market_metrics as ({{ get_coingecko_metrics("near") }}),
    defillama_data as ({{ get_defillama_metrics("near") }}),
    revenue_data as (
        select date, revenue_native, revenue from {{ ref("fact_near_revenue") }}
    ),
    github_data as ({{ get_github_metrics("near") }}),
    contract_data as ({{ get_contract_metrics("near") }}),
    p2p_metrics as ({{ get_p2p_metrics("near") }}),
    rolling_metrics as ({{ get_rolling_active_address_metrics("near") }}),
    da_metrics as (
        select date, blob_fees_native, blob_fees, blob_size_mib, avg_mib_per_second, avg_cost_per_mib_native, avg_cost_per_mib, submitters
        from {{ ref("fact_near_da_metrics") }}
    ), 
    near_dex_volumes as (
        select date, volume_usd as dex_volumes
        from {{ ref("fact_near_dex_volumes") }}
    ),
    application_fees AS (
    SELECT 
        DATE_TRUNC(DAY, date) AS date 
        , SUM(fees) AS application_fees
    FROM {{ ref("ez_protocol_datahub_by_chain") }}
    WHERE chain = 'near'
    GROUP BY 1
    ),
    near_supply_data as (
        select
            date
            , total_supply
            , issued_supply
            , circulating_supply
        from {{ ref("fact_near_supply_data") }}
    )
    , near_intents_volume as (
        select
            date
            , sum(volume_usd) as volume_usd
        from {{ ref("fact_near_intents_volume") }}
        group by date
    )
    , near_intent_fees as (
        select
            date
            , sum(fee_usd) as fee_usd
        from {{ ref("fact_near_intents_fees") }}
        group by date
    )
    , near_intents_base_fees as (
        select
            date
            , fee_usd
        from {{ ref("fact_near_intents_base_fees") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'market_metrics',
                'defillama_data',
                'revenue_data',
                'github_data',
                'contract_data',
                'p2p_metrics',
                'rolling_metrics',
                'da_metrics',
                'near_dex_volumes',
                'application_fees',
                'near_supply_data',
                'near_intents_volume',
                'near_intent_fees',
                'near_intents_base_fees'
            ]
        ) }}
    )

select
    date_spine.date
    , 'near' as artemis_id
    
    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , fundamental_data.dau as chain_dau
    , fundamental_data.dau as dau
    , rolling_metrics.mau as chain_mau
    , rolling_metrics.mau as mau
    , rolling_metrics.wau as chain_wau
    , rolling_metrics.wau as wau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns as txns
    , fundamental_data.avg_txn_fee AS chain_avg_txn_fee
    , fundamental_data.returning_users
    , fundamental_data.new_users
    , fundamental_data.low_sleep_users
    , fundamental_data.high_sleep_users
    , near_dex_volumes.dex_volumes as chain_spot_volume
    , defillama_data.tvl as chain_tvl
    , defillama_data.tvl as tvl
    , da_metrics.submitters as da_dau

    -- Fee Data
    , fundamental_data.fees_native as fees_native
    , fundamental_data.fees as fees
    , fundamental_data.fees as chain_fees
    , fundamental_data.median_txn_fee as chain_median_txn_fee
    , revenue_data.revenue as burned_fee_allocation

    -- Financial Statements
    -- Revenue = base fee burn + Intents referral fee buybacks (from 2026-02-23 fee switch, see https://near.org/blog/evolving-near-tokenomics).
    -- Intents base fees (gas) are NOT added here because they are already captured in the base fee burn.
    -- The bespoke near_intents_fees column sums BOTH referral + base fees as a volume metric.
    , coalesce(revenue_data.revenue_native, 0)
      + case when date_spine.date >= '2026-02-23'
             then coalesce(near_intent_fees.fee_usd, 0) / nullif(market_metrics.price, 0)
             else 0 end
      as revenue_native
    , coalesce(revenue_data.revenue, 0)
      + case when date_spine.date >= '2026-02-23'
             then coalesce(near_intent_fees.fee_usd, 0)
             else 0 end
      as revenue
    , coalesce(revenue_data.revenue, 0)
      + case when date_spine.date >= '2026-02-23'
             then coalesce(near_intent_fees.fee_usd, 0)
             else 0 end
      as passive_revenue

    -- Supply Data
    , near_supply_data.total_supply as total_supply_native
    , near_supply_data.issued_supply as outstanding_supply_native
    , near_supply_data.circulating_supply as circulating_supply_native

    -- Developer Metrics
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Bespoke Metrics
    , p2p_metrics.p2p_native_transfer_volume
    , p2p_metrics.p2p_token_transfer_volume
    , p2p_metrics.p2p_stablecoin_transfer_volume
    , p2p_metrics.p2p_transfer_volume
    , da_metrics.blob_fees_native
    , da_metrics.blob_fees
    , da_metrics.blob_size_mib
    , da_metrics.avg_mib_per_second
    , da_metrics.avg_cost_per_mib_native
    , da_metrics.avg_cost_per_mib
    , coalesce(chain_fees, 0) + coalesce(blob_fees, 0) + coalesce(p2p_transfer_volume, 0) + coalesce(near_dex_volumes.dex_volumes, 0) + coalesce(application_fees.application_fees, 0) as total_economic_activity
    , near_intents_volume.volume_usd as near_intents_volume
    , coalesce(near_intent_fees.fee_usd, 0) + coalesce(near_intents_base_fees.fee_usd, 0) as near_intents_fees

    -- Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join market_metrics using (date)
left join defillama_data using (date)
left join revenue_data using (date)
left join github_data using (date)
left join contract_data using (date)
left join p2p_metrics using (date)
left join rolling_metrics using (date)
left join da_metrics using (date)
left join near_dex_volumes using (date)
left join application_fees using (date)
left join near_supply_data using (date)
left join near_intents_volume using (date)
left join near_intent_fees using (date)
left join near_intents_base_fees using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
