-- depends_on {{ ref("fact_optimism_transactions_v2") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="OPTIMISM",
        database="optimism",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as ({{ get_fundamental_data_for_chain("optimism", "v2") }}),
    price_data as ({{ get_coingecko_metrics("optimism") }}),
    defillama_data as ({{ get_defillama_metrics("optimism") }}),
    stablecoin_data as ({{ get_stablecoin_metrics_by_chain("optimism", backfill_date) }}),
    github_data as ({{ get_github_metrics("optimism") }}),
    contract_data as ({{ get_contract_metrics("optimism") }}),
    expenses_data as (
        select date, chain, l1_data_cost_native, l1_data_cost
        from {{ ref("fact_optimism_l1_data_cost") }}
    ),  -- supply side revenue and fees
    nft_metrics as ({{ get_nft_metrics("optimism") }}),
    p2p_metrics as ({{ get_p2p_metrics("optimism") }}),
    rolling_metrics as ({{ get_rolling_active_address_metrics("optimism") }}),
    bridge_volume_metrics as (
        select date, bridge_volume
        from {{ ref("fact_optimism_bridge_bridge_volume") }}
        where chain is null
    ),
    bridge_flows_metrics as (
        select date, SUM(inflow) as inflow, SUM(outflow) as outflow
        from {{ ref("fact_optimism_bridge_bridge_volume") }}
        where chain is not null
        group by 1
    ),
    bridge_daa_metrics as (
        select date, bridge_daa
        from {{ ref("fact_optimism_bridge_bridge_daa") }}
    ),
    optimism_dex_volumes as (
        select date, daily_volume as dex_volumes, daily_volume_adjusted as adjusted_dex_volumes
        from {{ ref("fact_optimism_daily_dex_volumes") }}
    ),
    adjusted_dau_metrics as (
        select date, adj_daus as adjusted_dau
        from {{ ref("ez_optimism_adjusted_dau") }}
    )
    , token_incentives as (
        select
            date,
            sum(token_incentives) as token_incentives
        from {{ ref("fact_optimism_token_incentives") }}
        group by 1
    )
    , revenue_share as (
        select
            date,
            sum(revenue_share_native) as revenue_share_native,
            sum(revenue_share) as revenue_share
        from {{ ref("fact_optimism_revenue_share") }}
        group by 1
    )
    , mints_burns as (
        select
            date,
            mints_native,
            burns_native,
            cumulative_mints_native,
            cumulative_burns_native
        from {{ ref("fact_optimism_mints_burns") }}
    )
    , unvested_supply as (
        select
            date,
            total_vested_supply,
            1545523296 - total_vested_supply AS total_unvested_supply
        from {{ ref("fact_optimism_all_supply_events") }}
    )
    , owned_supply as (
        select
            date,
            native_balance AS foundation_owned_supply_native
        from {{ ref("fact_optimism_owned_supply") }}
        where contract_address = '0x4200000000000000000000000000000000000042'
    )
    , application_fees AS (
        SELECT
            DATE_TRUNC(DAY, date) AS date
            , SUM(COALESCE(fees, 0)) AS application_fees
        FROM {{ ref("ez_protocol_datahub_by_chain") }}
        where chain = 'optimism'
        GROUP BY 1
    )
    , chain_tvl as (
        {{ get_artemis_tvl_for_chain("optimism") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'price_data',
                'defillama_data',
                'stablecoin_data',
                'github_data',
                'contract_data',
                'expenses_data',
                'nft_metrics',
                'p2p_metrics',
                'rolling_metrics',
                'bridge_volume_metrics',
                'bridge_flows_metrics',
                'bridge_daa_metrics',
                'optimism_dex_volumes',
                'adjusted_dau_metrics',
                'token_incentives',
                'revenue_share',
                'mints_burns',
                'unvested_supply',
                'owned_supply',
                'application_fees',
                'chain_tvl'
            ]
        ) }}
    )

select
    date_spine.date
    , 'optimism' as artemis_id

    --Market Data
    , price
    , market_cap as market_cap
    , fdmc
    , chain_tvl.chain_tvl
    , chain_tvl.chain_tvl as tvl  -- keeping for backwards compatibility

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
    , median_txn_fee AS chain_median_txn_fee
    , returning_users
    , new_users
    , sybil_users
    , non_sybil_users
    , low_sleep_users
    , high_sleep_users
    , dau_over_100 AS dau_over_100_balance
    , nft_trading_volume AS chain_nft_trading_volume
    , p2p_native_transfer_volume
    , p2p_token_transfer_volume
    , p2p_transfer_volume
    , coalesce(artemis_stablecoin_transfer_volume, 0) - coalesce(stablecoin_data.p2p_stablecoin_transfer_volume, 0) as non_p2p_stablecoin_transfer_volume
    , coalesce(dune_dex_volumes_optimism.dex_volumes, 0) + coalesce(nft_trading_volume, 0) + coalesce(p2p_transfer_volume, 0) as settlement_volume
    , dune_dex_volumes_optimism.dex_volumes AS chain_spot_volume
    , dune_dex_volumes_optimism.adjusted_dex_volumes AS chain_spot_volume_adjusted
    , coalesce(fees, 0) - coalesce(l1_data_cost, 0) + coalesce(settlement_volume, 0) + coalesce(application_fees.application_fees, 0) as total_economic_activity

    --Fee Data
    , fees / price as fees_native
    , fees AS chain_fees
    , fees

    --Fee Allocation
    , l1_data_cost AS l1_fee_allocation
    , coalesce(fees, 0) - l1_data_cost as foundation_fee_allocation

    --Financial Statements
    , coalesce(fees_native, 0) + coalesce(revenue_share_native, 0) - l1_data_cost_native as revenue_native  -- supply side: fees paid to squencer - fees paied to l1 (L2 Revenue)
    , coalesce(fees, 0) + (coalesce(revenue_share, 0)) - l1_data_cost as revenue
    , coalesce(fees, 0) + (coalesce(revenue_share, 0)) - l1_data_cost as passive_revenue
    , coalesce(token_incentives.token_incentives, 0) as token_incentives
    , coalesce(revenue, 0) - coalesce(token_incentives.token_incentives, 0) as earnings

    -- Supply Metrics
    , cumulative_mints_native AS max_supply_native
    , cumulative_mints_native AS total_supply_native
    , foundation_owned_supply_native
    , cumulative_mints_native - cumulative_burns_native - foundation_owned_supply_native AS outstanding_supply_native
    , cumulative_mints_native - cumulative_burns_native - foundation_owned_supply_native - total_unvested_supply AS circulating_supply_native
    , total_unvested_supply

    --Developer Data
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem
    , weekly_contracts_deployed
    , weekly_contract_deployers

    --Stablecoin Data
    , stablecoin_total_supply
    , stablecoin_txns
    , stablecoin_dau
    , stablecoin_transfer_volume
    , stablecoin_tokenholder_count
    , artemis_stablecoin_txns
    , artemis_stablecoin_dau
    , artemis_stablecoin_transfer_volume
    , p2p_stablecoin_tokenholder_count
    , p2p_stablecoin_txns
    , p2p_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume

    --Bridge Data
    , bridge_volume
    , bridge_daa
    , bridge_flows_metrics.inflow
    , bridge_flows_metrics.outflow

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join price_data using (date)
left join defillama_data using (date)
left join stablecoin_data using (date)
left join expenses_data using (date)
left join github_data using (date)
left join contract_data using (date)
left join nft_metrics using (date)
left join p2p_metrics using (date)
left join rolling_metrics using (date)
left join bridge_volume_metrics using (date)
left join bridge_daa_metrics using (date)
left join bridge_flows_metrics using (date)
left join optimism_dex_volumes as dune_dex_volumes_optimism using (date)
left join adjusted_dau_metrics using (date)
left join token_incentives using (date)
left join revenue_share using (date)
left join mints_burns using (date)
left join unvested_supply using (date)
left join owned_supply using (date)
left join application_fees using (date)
left join chain_tvl using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
