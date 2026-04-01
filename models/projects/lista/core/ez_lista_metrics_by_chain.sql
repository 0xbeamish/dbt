{{
    config(
        materialized="table",
        snowflake_warehouse = 'LISTA',
        database = 'LISTA',
        schema = 'core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_chain'
    )
}}

with lista_lending_data as (
    select
        date
        , chain
        , sum(borrow) as borrow
        , sum(supply) as supply
        , sum(supply) + sum(collateral) as deposit
        , sum(collateral) as collateral
        , sum(tvl) as tvl
        , sum(interest_fees) as interest_fees
    from {{ ref("fact_lista_bsc_daily_metrics_by_market") }}
    group by 1, 2
)

, lista_dau_txns_fees as (
    SELECT
        block_timestamp::date as date,
        chain,
        count(distinct usr) as dau,
        count(*) as txns
    FROM {{ ref("fact_lista_bsc_events_agg") }}
    GROUP BY 1, 2
)
, lista_cdp_tvl as (
    SELECT
        date
        , chain
        , sum(balance) as cdp_tvl
    FROM {{ ref("fact_lista_cdp_vault_tvl") }}
    group by 1, 2
)


, date_spine as (
    {{ custom_date_spine(ctes_list=['lista_dau_txns_fees', 'lista_lending_data'], column_name='chain') }}
)
SELECT
    date_spine.date
    , 'lista' as artemis_id
    , date_spine.chain

    -- Standardized Metrics
    -- Usage Data
    , lista_dau_txns_fees.dau as lending_dau
    , lista_dau_txns_fees.txns as lending_txns
    , lista_lending_data.borrow as lending_loans
    , lista_lending_data.supply as lending_loan_capacity
    , lista_lending_data.deposit as lending_deposits
    , lista_lending_data.collateral as lending_collateral
    , lista_cdp_tvl.cdp_tvl as cdp_tvl
    , lista_lending_data.tvl as lending_tvl
    , coalesce(lista_lending_data.tvl, 0) + coalesce(lista_cdp_tvl.cdp_tvl, 0) as tvl
    
    -- Fee Metrics
    , lista_lending_data.interest_fees as lending_interest_fees
    , lista_lending_data.interest_fees as fees
    
from date_spine 
left join lista_lending_data using (date, chain)
left join lista_dau_txns_fees using (date, chain)
left join lista_cdp_tvl using (date, chain)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())