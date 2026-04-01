{{
    config(
        materialized="incremental",
        snowflake_warehouse="internet_computer",
        database="internet_computer",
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
    -- Latest data from ICP api is 2023-12-21
    icp_metrics as (select * from {{ ref("fact_internet_computer_fundamental_metrics_silver") }} where date > '2023-12-21')
    , icp_blocks as (select * from {{ ref("fact_internet_computer_block_count_silver") }})
    , icp_total_canister_state as (select * from {{ ref("fact_internet_computer_canister_total_state_silver") }})
    , icp_neuron_funds as (select * from {{ ref("fact_internet_computer_neuron_funds_silver") }})
    , market_data as ({{ get_coingecko_metrics("internet-computer") }})
    , defillama_data as ({{ get_defillama_metrics("icp") }})
    , supply_data as (
        select
            date
            , max_supply_native
            , total_supply_native
            , total_protocol_holdings
            , outstanding_supply_native
            , circulating_supply_native
        from {{ ref("fact_internet_computer_supply_data") }}
    )
    , date_spine as (
        select
            date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from supply_data) and to_date(sysdate())
    )
select
    date_spine.date
    , 'internet_computer' as artemis_id

    -- Standardized Metrics
    -- Market Data Metrics
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , defillama_data.tvl

    -- Chain Usage Metrics
    , dau AS chain_dau
    , dau
    , txns AS chain_txns
    , txns
    , icp_transaction_fees / txns AS chain_avg_txn_fee
    , dex_volumes AS chain_spot_volume

    -- Fees Metrics
    , total_native_fees * price AS chain_fees
    , total_native_fees * price AS fees
    , total_native_fees AS fees_native -- total transaction fees
    , icp_burned AS burned_fee_allocation_native
    , icp_burned * price AS burned_fee_allocation

    -- Financial Metrics
    , icp_burned * price as passive_revenue
    , icp_burned * price as revenue

    -- Supply Metrics
    , icp_burned AS burns_native
    , supply_data.max_supply_native
    , supply_data.total_supply_native
    , supply_data.outstanding_supply_native
    , supply_data.circulating_supply_native

    -- Bespoke metrics
    , total_transactions
    , update_txns
    , icp_txns
    , neurons_total -- accounts that are staking ICP
    , avg_tps as average_tps
    , avg_blocks_per_second
    , nns_tvl_native * price as nns_tvl -- same as total icp staked in NNS
    , nns_tvl_native 
    , nns_proposal_count
    , neuron_funds_staked_native as neuron_funds_staked_native
    , neuron_funds_staked_native * price as neuron_funds_staked
    , total_canister_state_tib
    , total_registered_canister_count -- total cannister count 
    , canister_memory_usage_gb -- cannister state
    , one_year_staking_apy
    , ckbtc_total_supply
    , cycle_burn_rate_average
    , total_internet_identity_user_count
    , icp_blocks.block_count
    , 5 as storage_cost

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join market_data using (date)
left join icp_metrics using (date)
left join icp_blocks using (date)
left join icp_total_canister_state using (date)
left join icp_neuron_funds using (date)
left join defillama_data using (date)
left join supply_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
