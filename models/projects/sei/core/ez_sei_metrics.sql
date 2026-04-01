-- depends_on {{ ref("fact_sei_transactions_v2") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="SEI",
        database="sei",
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
    sei_combined_fundamental_metrics as ( SELECT * FROM {{ ref("fact_sei_fundamental_data") }} ) -- Calculating fundamental metrics outside the EZ Metrics table to save time in the EZ Metrics Job
    , sei_fundamental_metrics as (
        select * 
        from {{ ref("fact_sei_daa_txns_gas_gas_usd_revenue") }}
    )
    , rolling_metrics as ({{ get_rolling_active_address_metrics("sei") }})
    , contract_data as ({{ get_contract_metrics("sei") }})
    , sei_avg_block_time as (
        select * 
        from {{ ref("fact_sei_avg_block_time_silver") }}
    )
    , market_metrics as ({{ get_coingecko_metrics("sei-network") }})
    , defillama_data as ({{ get_defillama_metrics("sei") }})
    , sei_evm_fundamental_metrics as (
        select * 
        from {{ref("fact_sei_evm_fundamental_metrics_silver")}}
    )
    , sei_evm_avg_block_time as (
        select * 
        from {{ ref("fact_sei_evm_avg_block_time_silver") }}
    )
    , sei_emissions as (
        select 
            date
            , coalesce(rewards_amount, 0) as mints_native
            , sum(coalesce(rewards_amount, 0)) over (order by date rows between unbounded preceding and current row) as cumulative_mints_native
        from {{ ref("fact_sei_emissions") }}
    )
    , sei_dex_volumes as (
        select date, coalesce(daily_volume, 0) as dex_volumes, coalesce(daily_volume_adjusted, 0) as adjusted_dex_volumes
        from {{ ref("fact_sei_daily_dex_volumes") }}
    )
    , sei_supply as (
        select date, total_supply_native, foundation_cumulative_supply, eco_system_cumulative_supply, team_cumulative_supply, private_cumulative_supply, binance_cumulative_supply
        from {{ ref("fact_sei_supply_data") }}
    )
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'sei_combined_fundamental_metrics',
                'sei_fundamental_metrics',
                'rolling_metrics',
                'contract_data',
                'sei_avg_block_time',
                'market_metrics',
                'defillama_data',
                'sei_evm_fundamental_metrics',
                'sei_evm_avg_block_time',
                'sei_emissions',
                'sei_dex_volumes',
                'sei_supply'
            ]
        ) }}
    )
select
    date_spine.date
    , 'sei' as artemis_id
    , 'sei' as chain
    
    -- Standardized Metrics
    
    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , sei_combined_fundamental_metrics.dau as chain_dau
    , sei_combined_fundamental_metrics.dau as dau
    , sei_combined_fundamental_metrics.txns as chain_txns
    , sei_combined_fundamental_metrics.txns as txns
    , rolling_metrics.mau as chain_mau
    , rolling_metrics.wau as chain_wau
    , (sei_avg_block_time.wasm_avg_block_time + sei_evm_avg_block_time.evm_avg_block_time) / 2 as chain_avg_block_time
    , (sei_fundamental_metrics.wasm_avg_tps + sei_evm_fundamental_metrics.evm_avg_tps) / 2 as chain_avg_tps
    , sei_dex_volumes.dex_volumes AS chain_spot_volume
    , sei_dex_volumes.adjusted_dex_volumes as adjusted_dex_volumes

    -- Fee Data
    , sei_evm_fundamental_metrics.evm_gas as fees_native
    , sei_evm_fundamental_metrics.evm_gas_usd as chain_fees
    , sei_evm_fundamental_metrics.evm_gas_usd as fees
    , sei_combined_fundamental_metrics.median_txn_fee as chain_median_txn_fee
    , sei_combined_fundamental_metrics.avg_txn_fee as chain_avg_txn_fee
    , sei_combined_fundamental_metrics.avg_txn_fee as avg_txn_fee

    -- Financial Statements
    , sei_combined_fundamental_metrics.fees as active_revenue -- 100% goes to centralized validators and delegators (Delegated Proof-of-Stake)
    , 0 as passive_revenue
    , sei_combined_fundamental_metrics.fees_native as revenue_native
    , active_revenue + passive_revenue as revenue
    
    -- Supply Metrics
    , coalesce(sei_emissions.mints_native, 0) as gross_emissions_native
    , sei_supply.total_supply_native as total_supply_native
    , coalesce(sei_supply.total_supply_native, 0) - coalesce(sei_supply.foundation_cumulative_supply, 0) - coalesce(sei_supply.eco_system_cumulative_supply, 0) + coalesce(sei_emissions.cumulative_mints_native, 0) as outstanding_supply_native
    , coalesce(outstanding_supply_native, 0) - coalesce(sei_supply.team_cumulative_supply, 0) - coalesce(sei_supply.private_cumulative_supply, 0) + coalesce(sei_supply.binance_cumulative_supply, 0) as circulating_supply_native
    -- Token Turnover/Other Data
    , market_metrics.token_turnover_circulating
    , market_metrics.token_turnover_fdv

    -- Developer Metrics
    , weekly_contracts_deployed
    , weekly_contract_deployers

    -- Bespoke Metrics
    , sei_fundamental_metrics.wasm_txns
    , sei_fundamental_metrics.wasm_daa as wasm_dau
    , sei_fundamental_metrics.wasm_returning_users
    , sei_fundamental_metrics.wasm_new_users
    , sei_fundamental_metrics.wasm_gas as wasm_fees_native
    , sei_fundamental_metrics.wasm_gas_usd as wasm_fees
    , sei_fundamental_metrics.wasm_avg_tps as wasm_avg_tps
    , sei_avg_block_time.wasm_avg_block_time as wasm_avg_block_time
    , sei_evm_avg_block_time.evm_avg_block_time as evm_avg_block_time
    , sei_evm_fundamental_metrics.evm_new_users
    , sei_evm_fundamental_metrics.evm_returning_users
    , sei_evm_fundamental_metrics.evm_txns
    , sei_evm_fundamental_metrics.evm_daa as evm_dau
    , sei_evm_fundamental_metrics.evm_avg_tps
    , sei_evm_fundamental_metrics.evm_gas as evm_fees_native
    , sei_evm_fundamental_metrics.evm_gas_usd as evm_fees
    , sei_combined_fundamental_metrics.new_users
    , sei_combined_fundamental_metrics.returning_users
    , defillama_data.tvl

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join sei_combined_fundamental_metrics using (date)
left join contract_data using (date)
left join sei_fundamental_metrics using (date)
left join sei_evm_fundamental_metrics using (date)
left join rolling_metrics using (date)
left join sei_avg_block_time using (date)
left join sei_evm_avg_block_time using (date)
left join market_metrics using (date)
left join defillama_data using (date)
left join sei_emissions using (date)
left join sei_dex_volumes using (date)
left join sei_supply using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < date(sysdate())
