{{
    config(
        materialized="incremental",
        snowflake_warehouse = 'LISTA',
        database = 'LISTA',
        schema = 'core',
        alias = 'ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
 }}

 {% set backfill_date = var("backfill_date", None) %}

with lista_lending_data as (
    select
        date
        , sum(borrow) as borrow
        , sum(supply) as supply
        , sum(supply) + sum(collateral) as deposit
        , sum(collateral) as collateral
        , sum(tvl) as tvl
        , sum(interest_fees) as interest_fees
    from {{ ref("fact_lista_bsc_daily_metrics_by_market") }}
    group by 1
)
, lista_dau_txns_fees as (
    SELECT
        block_timestamp::date as date,
        count(distinct usr) as dau,
        count(*) as txns
    FROM {{ ref("fact_lista_bsc_events_agg") }}
    GROUP BY 1
)
, lista_cdp_tvl as (
    select
        date
        , sum(balance) as cdp_tvl
    from {{ ref("fact_lista_cdp_vault_tvl") }}
    group by 1
)
, market_metrics as (
    {{ get_coingecko_metrics('lista') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'lista_lending_data', 
            'lista_dau_txns_fees', 
            'lista_cdp_tvl',
            'market_metrics'
        ]
    ) }}
)

SELECT 
    date_spine.date
    , 'lista' as artemis_id
    
    -- Standardized Metrics

    -- Market Data
    , market_metrics.price
    , market_metrics.market_cap
    , market_metrics.fdmc
    , market_metrics.token_volume

    -- Usage Data
    , lista_dau_txns_fees.dau as lending_dau
    , lista_dau_txns_fees.dau as dau
    , lista_dau_txns_fees.txns as lending_txns
    , lista_dau_txns_fees.txns as txns
    , lista_lending_data.borrow as lending_loans
    , lista_lending_data.supply as lending_loan_capacity
    , lista_lending_data.deposit as lending_deposits
    , lista_lending_data.collateral as lending_collateral
    , lista_cdp_tvl.cdp_tvl as cdp_tvl
    , lista_lending_data.tvl as lending_tvl
    , coalesce(lista_lending_data.tvl, 0) + coalesce(lista_cdp_tvl.cdp_tvl, 0) as tvl
    
    -- Financial Statements (Interest goes to Liquidity Suppliers (Lenders) + Vaults Performance Fees)
    , lista_lending_data.interest_fees as lending_interest_fees
    , lista_lending_data.interest_fees as fees
    
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join lista_lending_data using (date)
left join lista_dau_txns_fees using (date)
left join lista_cdp_tvl using (date)
left join market_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())