{{
    config(
        materialized="incremental",
        snowflake_warehouse="TON",
        database="ton",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select 
            date
            , coalesce(txns, 0) as transaction_nodes
        from {{ ref("fact_ton_daa_txns_gas_gas_usd_revenue_revenue_native") }}
    ), 
    ton_apps_fundamental_data as (
        select 
            date
            , dau
            , fees_native
            , txns
            , avg_txn_fee_native
        from {{ ref("fact_ton_fundamental_metrics") }}
    )
    , market_metrics as ({{ get_coingecko_metrics("the-open-network") }})
    , defillama_data as ({{ get_defillama_metrics("ton") }})
    , stablecoin_data as ({{ get_stablecoin_metrics_by_chain("ton", backfill_date) }})
    , github_data as ({{ get_github_metrics("ton") }})
    , rolling_metrics as ({{ get_rolling_active_address_metrics("ton") }})
    , block_rewards_data as (
        select date, coalesce(block_rewards_native, 0) as block_rewards_native
        from {{ ref("fact_ton_minted") }}
    )
    , supply_data as (
        select 
            date
            , coalesce(premine_unlocks_native, 0) as premine_unlocks_native
            , coalesce(gross_emissions_native, 0) as gross_emissions_native
            , coalesce(burns_native, 0) as burns_native
            , coalesce(net_supply_change_native, 0) as net_supply_change_native
            , coalesce(max_supply_native, 0) as max_supply_native
            , coalesce(total_supply_native, 0) as total_supply_native
            , coalesce(foundation_owned, 0) as foundation_owned
            , coalesce(issued_supply_native, 0) as issued_supply_native
            , coalesce(unvested_tokens, 0) as unvested_tokens
            , coalesce(circulating_supply_native, 0) as circulating_supply_native
        from {{ ref("fact_ton_supply_data") }}
    )
    , staking_data as (
        select date, total_staked_native
        from {{ ref("fact_ton_total_staked") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'ton_apps_fundamental_data',
                'market_metrics',
                'defillama_data',
                'stablecoin_data',
                'github_data',
                'rolling_metrics',
                'block_rewards_data',
                'supply_data',
                'staking_data'
            ]
        ) }}
    )
select
    date_spine.date
    , 'ton' as artemis_id
    , 'ton' as chain
    
    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume
    
    -- Usage Data
    , ton_apps_fundamental_data.dau as chain_dau
    , ton_apps_fundamental_data.dau as dau
    , ton_apps_fundamental_data.txns as chain_txns
    , ton_apps_fundamental_data.txns as txns
    , ton_apps_fundamental_data.avg_txn_fee_native * price AS chain_avg_txn_fee
    , defillama_data.tvl as chain_tvl
    , defillama_data.tvl as tvl
    , staking_data.total_staked_native as total_staked_native

    -- Fee Data
    , ton_apps_fundamental_data.fees_native as fees_native
    , ton_apps_fundamental_data.fees_native * market_metrics.price as chain_fees
    , ton_apps_fundamental_data.fees_native * market_metrics.price as fees
    , (ton_apps_fundamental_data.fees_native * market_metrics.price) / 2 as burned_fee_allocation
    , (ton_apps_fundamental_data.fees_native * market_metrics.price) / 2 as validator_fee_allocation
    , (ton_apps_fundamental_data.fees_native) / 2 as validator_fee_allocation_native

    -- Financial Statement Metrics
    , ton_apps_fundamental_data.fees_native / 2 as revenue_native
    , (ton_apps_fundamental_data.fees_native * market_metrics.price) / 2 as passive_revenue
    , (ton_apps_fundamental_data.fees_native * market_metrics.price) / 2 as revenue
    
    -- Developer Metrics
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem
    
    -- Supply Metrics
    , block_rewards_data.block_rewards_native * market_metrics.price as gross_emissions
    , block_rewards_data.block_rewards_native as gross_emissions_native
    , supply_data.max_supply_native
    , supply_data.burns_native
    , supply_data.burns_native * market_metrics.price as burns
    , supply_data.total_supply_native
    , supply_data.issued_supply_native as outstanding_supply_native
    , supply_data.premine_unlocks_native
    , supply_data.circulating_supply_native

    -- Stablecoin Metrics
    , stablecoin_data.stablecoin_total_supply
    , stablecoin_data.stablecoin_txns
    , stablecoin_data.stablecoin_dau
    , stablecoin_data.stablecoin_transfer_volume
    , stablecoin_data.stablecoin_tokenholder_count
    , stablecoin_data.artemis_stablecoin_txns
    , stablecoin_data.artemis_stablecoin_dau
    , stablecoin_data.artemis_stablecoin_transfer_volume
    , stablecoin_data.p2p_stablecoin_txns
    , stablecoin_data.p2p_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume
    , stablecoin_data.p2p_stablecoin_tokenholder_count

    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Bespoke Metrics
    , fundamental_data.transaction_nodes

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join supply_data using (date)
left join ton_apps_fundamental_data using (date)
left join market_metrics using (date)
left join defillama_data using (date)
left join github_data using (date)
left join fundamental_data using (date)
left join stablecoin_data using (date)
left join rolling_metrics using (date)
left join block_rewards_data using (date)
left join staking_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())