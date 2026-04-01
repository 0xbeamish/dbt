-- depends_on {{ ref("fact_bitcoin_issuance_circulating_supply_silver") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="BITCOIN",
        database="bitcoin",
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
    fundamental_data as (
        select
            date,
            sum(txns) as txns,
            sum(daa) as dau,
            sum(fees_native) as fees_native,
            sum(fees) as fees,
            sum(fees) / sum(txns) as avg_txn_fee,
            sum(revenue) as revenue,
            'bitcoin' as chain
        from
            (
                {{
                    dbt_utils.union_relations(
                        relations=[
                            ref("fact_bitcoin_daa"),
                            ref("fact_bitcoin_txns"),
                            ref("fact_bitcoin_fees_revenue"),
                        ]
                    )
                }}
            )
        group by 1
    ),
    issuance_data as ({{ get_issuance_metrics("bitcoin") }}),
    price_data as ({{ get_coingecko_metrics("bitcoin") }}),
    artemis_tvl AS ({{ get_artemis_tvl_for_chain("bitcoin") }}),
    github_data as ({{ get_github_metrics("bitcoin") }}),
    rolling_metrics as ({{ get_rolling_active_address_metrics("bitcoin") }}),
    onchain_etf_metrics as (
        SELECT
            date,
            sum(net_etf_flow_native) as onchain_etf_flow_native,
            sum(net_etf_flow) as onchain_etf_flow,
            sum(cumulative_etf_flow_native) as onchain_cumulative_etf_flow_native,
            sum(cumulative_etf_flow) as onchain_cumulative_etf_flow
        FROM {{ ref("ez_bitcoin_etf_metrics") }}
        GROUP BY 1
    ),
    coinglass_etf_metrics as (
        SELECT
            date,
            SUM(etf_flows) as etf_flows,
            SUM(etf_flows_native) as etf_flows_native,
            SUM(etf_aum) as etf_aum,
            SUM(etf_aum_native) as etf_aum_native,
            SUM(etf_spot_volume) as etf_spot_volume
        FROM {{ ref("agg_coinglass_etf_metrics_by_ticker") }}
        WHERE asset = 'bitcoin'
        GROUP BY date
    ),
    bitcoin_dex_volumes as (
        SELECT
            date,
            volume_usd as dex_volumes
        FROM {{ ref("fact_bitcoin_dex_volumes") }}
    )


    , net_emissions_holder_revenue as (
        WITH daily_values AS (
            SELECT
                i.date AS date 
                , COALESCE(i.issuance, 0) * p.price as net_emissions 
                , 0 AS holder_revenue 
            FROM issuance_data i
            LEFT JOIN price_data p using (date)
        )
        SELECT 
            DATE_TRUNC(MONTH, date) AS date
            , SUM(holder_revenue) - SUM(net_emissions) AS token_holder_value_accrual
            , CASE WHEN SUM(holder_revenue) = 0 THEN 0 ELSE SUM(net_emissions) / SUM(holder_revenue) END AS net_emissions_to_holder_revenue
        FROM daily_values
        GROUP BY 1
    )
    , hashrate_data as (
        SELECT
            date,
            daily_hashrate as hashrate_th,
            difficulty,
            avg_block_time
        FROM {{ ref("fact_bitcoin_hashrate") }}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=[
                'fundamental_data', 'price_data', 'artemis_tvl', 'github_data',
                'rolling_metrics', 'onchain_etf_metrics', 'coinglass_etf_metrics', 'bitcoin_dex_volumes',
                'net_emissions_holder_revenue', 'hashrate_data'
            ]
        ) }}
    )

select
    date_spine.date
    , 'bitcoin' as artemis_id

    -- Market Data Metrics
    , price
    , market_cap as market_cap
    , fdmc
    , artemis_tvl.chain_tvl as tvl

    --Usage Data
    , dau AS chain_dau
    , dau
    , wau AS chain_wau
    , wau
    , mau AS chain_mau
    , mau
    , txns AS chain_txns
    , txns
    , avg_txn_fee AS chain_avg_txn_fee
    , bitcoin_dex_volumes.dex_volumes AS chain_spot_volume

    --Fee Data
    , fees_native
    , fees as chain_fees
    , fees
    , fees_native as validator_fee_allocation_native
    
    --Financial Statements
    , 0 AS passive_revenue
    , 0 AS revenue
    , coalesce(issuance * price, 0) AS token_incentives
    , coalesce(revenue, 0) - coalesce(token_incentives, 0) AS earnings

    --Supply Data
    , issuance AS gross_emissions_native
    , circulating_supply AS circulating_supply_native
    , circulating_supply AS total_supply_native
    
    --Developer Data
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem
    
    --ETF Data (Onchain tracking)
    , onchain_etf_flow_native
    , onchain_etf_flow
    , onchain_cumulative_etf_flow_native
    , onchain_cumulative_etf_flow

    --ETF Data (Coinglass API - issuer reported)
    , etf_flows
    , etf_flows_native
    , etf_aum
    , etf_aum_native
    , etf_aum / nullif(market_cap, 0) as etf_aum_to_mcap
    , etf_spot_volume

    -- Bespoke Metrics
    , nmt.token_holder_value_accrual
    , nmt.net_emissions_to_holder_revenue
    , hashrate_data.hashrate_th
    , hashrate_data.difficulty
    , hashrate_data.avg_block_time as chain_avg_block_time

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join issuance_data using (date)
left join price_data using (date)
left join artemis_tvl using (date)
left join github_data using (date)
left join rolling_metrics using (date)
left join onchain_etf_metrics using (date)
left join coinglass_etf_metrics using (date)
left join bitcoin_dex_volumes using (date)
left join net_emissions_holder_revenue nmt using (date)
left join hashrate_data using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
and date_spine.date < to_date(sysdate())
