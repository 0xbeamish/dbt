-- depends_on: {{ ref("fact_polkadot_rolling_active_addresses") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLKADOT",
        database="polkadot",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date,
            chain,
            txns,
            dau,
            wau, 
            mau, 
            fees_native,
            fees_usd as fees,
            burns,
            fees_usd as revenue,
            fees_native as revenue_native
        from {{ ref("fact_polkadot_fundamental_metrics") }}
    ),
    collectives_fundamental_data as (
        select
            date, 
            txns,
            dau, 
            wau, 
            mau, 
            fees_native, 
            fees_usd as fees
        from {{ ref("fact_collectives_fundamental_metrics") }}
    ),
    people_fundamental_data as (
        select
            date, 
            txns,
            dau, 
            wau, 
            mau, 
            fees_native, 
            fees_usd as fees
        from {{ ref("fact_people_fundamental_metrics") }}
    ),
    coretime_fundamental_data as (
        select
            date, 
            txns,
            dau, 
            wau, 
            mau, 
            fees_native, 
            fees_usd as fees
        from {{ ref("fact_coretime_fundamental_metrics") }}
    ),
    bridgehub_fundamental_data as (
        select
            date, 
            txns,
            dau, 
            wau, 
            mau, 
            fees_native, 
            fees_usd as fees
        from {{ ref("fact_polkadot_bridgehub_fundamental_metrics") }}
    ),
    asset_hub_fundamental_data as (
        select
            date,
            txns,
            dau, 
            wau, 
            mau, 
            fees_native, 
            fees_usd as fees
        from {{ ref("fact_polkadot_asset_hub_fundamental_metrics") }}
    ),
    issued_supply_metrics as (
        select 
            date,
            max_supply_to_date as max_supply_native,
            total_supply_to_date as total_supply_native,
            issued_supply as issued_supply_native,
            float as circulating_supply_native
        from {{ ref("fact_polkadot_issued_supply_and_float") }}
    ),
    price_data as ({{ get_coingecko_metrics("polkadot") }}),
    defillama_data as ({{ get_defillama_metrics("polkadot") }}),
    github_data as ({{ get_github_metrics("polkadot") }}),
    rolling_metrics as ({{ get_rolling_active_address_metrics("polkadot") }}), 
    date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date between (select min(date) from fundamental_data) and to_date(sysdate())
    )
select
    date_spine.date
    , 'polkadot' as artemis_id

    --Market Data 
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc

    --Chain Data
    , coalesce(fundamental_data.dau, 0) + coalesce(collectives_fundamental_data.dau, 0) + coalesce(people_fundamental_data.dau, 0) + coalesce(coretime_fundamental_data.dau, 0) + coalesce(bridgehub_fundamental_data.dau, 0) + coalesce(asset_hub_fundamental_data.dau, 0) as chain_dau
    , coalesce(fundamental_data.dau, 0) + coalesce(collectives_fundamental_data.dau, 0) + coalesce(people_fundamental_data.dau, 0) + coalesce(coretime_fundamental_data.dau, 0) + coalesce(bridgehub_fundamental_data.dau, 0) + coalesce(asset_hub_fundamental_data.dau, 0) as dau
    , coalesce(fundamental_data.wau, 0) + coalesce(collectives_fundamental_data.wau, 0) + coalesce(people_fundamental_data.wau, 0) + coalesce(coretime_fundamental_data.wau, 0) + coalesce(bridgehub_fundamental_data.wau, 0) + coalesce(asset_hub_fundamental_data.wau, 0) as chain_wau
    , coalesce(fundamental_data.wau, 0) + coalesce(collectives_fundamental_data.wau, 0) + coalesce(people_fundamental_data.wau, 0) + coalesce(coretime_fundamental_data.wau, 0) + coalesce(bridgehub_fundamental_data.wau, 0) + coalesce(asset_hub_fundamental_data.wau, 0) as wau
    , coalesce(fundamental_data.mau, 0) + coalesce(collectives_fundamental_data.mau, 0) + coalesce(people_fundamental_data.mau, 0) + coalesce(coretime_fundamental_data.mau, 0) + coalesce(bridgehub_fundamental_data.mau, 0) + coalesce(asset_hub_fundamental_data.mau, 0) as chain_mau
    , coalesce(fundamental_data.mau, 0) + coalesce(collectives_fundamental_data.mau, 0) + coalesce(people_fundamental_data.mau, 0) + coalesce(coretime_fundamental_data.mau, 0) + coalesce(bridgehub_fundamental_data.mau, 0) + coalesce(asset_hub_fundamental_data.mau, 0) as mau
    , coalesce(fundamental_data.txns, 0) + coalesce(collectives_fundamental_data.txns, 0) + coalesce(people_fundamental_data.txns, 0) + coalesce(coretime_fundamental_data.txns, 0) + coalesce(bridgehub_fundamental_data.txns, 0) + coalesce(asset_hub_fundamental_data.txns, 0) as chain_txns
    , coalesce(fundamental_data.txns, 0) + coalesce(collectives_fundamental_data.txns, 0) + coalesce(people_fundamental_data.txns, 0) + coalesce(coretime_fundamental_data.txns, 0) + coalesce(bridgehub_fundamental_data.txns, 0) + coalesce(asset_hub_fundamental_data.txns, 0) as txns
    , (coalesce(fundamental_data.fees, 0) + coalesce(collectives_fundamental_data.fees, 0) + coalesce(people_fundamental_data.fees, 0) + coalesce(coretime_fundamental_data.fees, 0) + coalesce(bridgehub_fundamental_data.fees, 0) + coalesce(asset_hub_fundamental_data.fees, 0)) 
        / nullif((coalesce(fundamental_data.txns, 0) + coalesce(collectives_fundamental_data.txns, 0) + coalesce(people_fundamental_data.txns, 0) + coalesce(coretime_fundamental_data.txns, 0) + coalesce(bridgehub_fundamental_data.txns, 0) + coalesce(asset_hub_fundamental_data.txns, 0)),0) as chain_avg_txn_fee 
    , tvl
   
    --Fee Data
    , coalesce(fundamental_data.fees_native, 0) + coalesce(collectives_fundamental_data.fees_native, 0) + coalesce(people_fundamental_data.fees_native, 0) + coalesce(coretime_fundamental_data.fees_native, 0) + coalesce(bridgehub_fundamental_data.fees_native, 0) + coalesce(asset_hub_fundamental_data.fees_native, 0) as fees_native
    , coalesce(fundamental_data.fees, 0) + coalesce(collectives_fundamental_data.fees, 0) + coalesce(people_fundamental_data.fees, 0) + coalesce(coretime_fundamental_data.fees, 0) + coalesce(bridgehub_fundamental_data.fees, 0) + coalesce(asset_hub_fundamental_data.fees, 0) as chain_fees
    , coalesce(fundamental_data.fees, 0) + coalesce(collectives_fundamental_data.fees, 0) + coalesce(people_fundamental_data.fees, 0) + coalesce(coretime_fundamental_data.fees, 0) + coalesce(bridgehub_fundamental_data.fees, 0) + coalesce(asset_hub_fundamental_data.fees, 0) as fees

    --Fee Allocation
    , coalesce(fundamental_data.fees, 0) + coalesce(collectives_fundamental_data.fees, 0) + coalesce(people_fundamental_data.fees, 0) + coalesce(coretime_fundamental_data.fees, 0) + coalesce(bridgehub_fundamental_data.fees, 0) + coalesce(asset_hub_fundamental_data.fees, 0) as treasury_fee_allocation

    --Financial Statements
    , coalesce(fundamental_data.fees_native, 0) + coalesce(collectives_fundamental_data.fees_native, 0) + coalesce(people_fundamental_data.fees_native, 0) + coalesce(coretime_fundamental_data.fees_native, 0) + coalesce(bridgehub_fundamental_data.fees_native, 0) + coalesce(asset_hub_fundamental_data.fees_native, 0) as revenue_native
    , coalesce(fundamental_data.fees, 0) + coalesce(collectives_fundamental_data.fees, 0) + coalesce(people_fundamental_data.fees, 0) + coalesce(coretime_fundamental_data.fees, 0) + coalesce(bridgehub_fundamental_data.fees, 0) + coalesce(asset_hub_fundamental_data.fees, 0) as revenue
    , coalesce(fundamental_data.fees, 0) + coalesce(collectives_fundamental_data.fees, 0) + coalesce(people_fundamental_data.fees, 0) + coalesce(coretime_fundamental_data.fees, 0) + coalesce(bridgehub_fundamental_data.fees, 0) + coalesce(asset_hub_fundamental_data.fees, 0) * 0.8 as passive_revenue -- 80% to treasury https://web.archive.org/web/20250825120049/https://wiki.polkadot.com/learn/learn-polkadot-opengov-treasury/
    , coalesce(fundamental_data.fees, 0) + coalesce(collectives_fundamental_data.fees, 0) + coalesce(people_fundamental_data.fees, 0) + coalesce(coretime_fundamental_data.fees, 0) + coalesce(bridgehub_fundamental_data.fees, 0) + coalesce(asset_hub_fundamental_data.fees, 0) * 0.2 as active_revenue -- 20% to block producers https://web.archive.org/web/20250825120049/https://wiki.polkadot.com/learn/learn-polkadot-opengov-treasury/

    -- Issued Supply Metrics
    , issued_supply_metrics.max_supply_native
    , issued_supply_metrics.total_supply_native
    , issued_supply_metrics.issued_supply_native as outstanding_supply_native
    , issued_supply_metrics.circulating_supply_native

    -- Developer Metrics
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join collectives_fundamental_data using (date)
left join people_fundamental_data using (date)
left join coretime_fundamental_data using (date)
left join bridgehub_fundamental_data using (date)
left join asset_hub_fundamental_data using (date)
left join price_data using (date)
left join defillama_data using (date)
left join github_data using (date)
left join rolling_metrics using (date)
left join issued_supply_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())