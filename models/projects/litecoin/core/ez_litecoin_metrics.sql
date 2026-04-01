{{
    config(
        materialized="incremental",
        snowflake_warehouse="LITECOIN",
        database="litecoin",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    github_data as ({{ get_github_metrics("litecoin") }}),
    price_data as ({{ get_coingecko_metrics("litecoin") }}),
    -- Daily transaction metrics from transactions
    transaction_metrics as (
        select
            date_trunc('day', block_timestamp) as date,
            count(*) as txns,
            sum(fee) / 100000000 as fees_native, -- Convert satoshis to LTC
            avg(fee) / 100000000 as avg_txn_fee,
            0 as revenue_native, -- Revenue in LTC
            'litecoin' as chain
        from {{ ref("fact_litecoin_transactions") }}
        group by 1
    ),
    -- Block metrics and issuance
    block_metrics as (
        select
            date_trunc('day', timestamp) as date,
            count(*) as blocks_mined,
            sum(transaction_count) as total_transactions,
            sum(weight) as total_weight,
            sum(size) as total_size,
            avg(transaction_count) as avg_transactions_per_block,
            sum(case 
                when number < 840000 then 50
                when number < 1680000 then 25
                when number < 2520000 then 12.5
                when number < 3360000 then 6.25
                when number < 4200000 then 3.125
                else 1.5625
            end) as issuance
        from {{ ref("fact_litecoin_blocks") }}
        group by 1
    ),
    -- Calculate active addresses (unique addresses in inputs)
    active_addresses as (
        select
            date_trunc('day', block_timestamp) as date,
            count(distinct f.value) as dau
        from {{ ref("fact_litecoin_inputs") }}, 
             lateral flatten(input => addresses) f
        group by 1
    ),
    -- Calculate rolling metrics (7-day and 30-day)
    rolling_metrics as (
        select
            date,
            sum(dau) over (order by date rows between 6 preceding and current row) as wau,
            sum(dau) over (order by date rows between 29 preceding and current row) as mau
        from active_addresses
    )
    , supply_metrics as (
        SELECT
            date,
            max_supply,
            uncreated_tokens,
            total_supply,
            issued_supply,
            circulating_supply
        FROM {{ ref("fact_litecoin_supply") }}
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM transaction_metrics)
        AND date < to_date(sysdate())
    )
select
    ds.date,
    'litecoin' as artemis_id, 

    -- Standardized Metrics
    tm.txns,
    aa.dau,
    rm.wau,
    rm.mau,
    tm.fees_native,
    tm.fees_native * pd.price as fees,
    tm.avg_txn_fee,
    0 as revenue_native,
    0 as passive_revenue,
    0 as revenue,
    bm.issuance,
    sm.circulating_supply as circulating_supply_native,
    sm.total_supply as total_supply_native,
    sm.issued_supply as outstanding_supply_native,
    gd.weekly_commits_core_ecosystem,
    gd.weekly_commits_sub_ecosystem,
    gd.weekly_developers_core_ecosystem,
    pd.price,
    pd.price * sm.circulating_supply as market_cap,
    pd.price * sm.circulating_supply as fdmc,
    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine ds
left join transaction_metrics tm using(date)
left join block_metrics bm using(date)
left join supply_metrics sm using(date)
left join active_addresses aa using(date)
left join rolling_metrics rm using(date)
left join price_data pd using(date)
left join github_data gd using(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate()) 