{{
    config(
        materialized="table",
        snowflake_warehouse="FIGR_HELOC",
        database="figr_heloc",
        schema="core",
        alias="ez_metrics_by_protocol",
        tags=["ez_metrics", "ai_agent_enabled"],
    )
}}

with figr_heloc as (
    select
        date
        , 'HELOC' as protocol
        , lending_loans
    from {{ ref('ez_figr_heloc_metrics') }}
    where date = '2025-11-30'
)

, tradable as (
    select
        date
        , 'Tradable' as protocol
        , lending_loans
    from {{ ref('ez_tradable_metrics') }}
)

, maple as ( 
    select
        date
        , 'Maple' as protocol
        , lending_loans
    from {{ ref('ez_maple_metrics') }}
    where date = '2025-11-30'
)

, truefi as (
    select
        date
        , 'TrueFi' as protocol
        , lending_loans
    from {{ ref('ez_truefi_metrics') }}
)

, pact as (
    select
        date
        , 'PACT' as protocol
        , lending_loans
    from {{ ref('ez_pact_metrics') }}
)

, intain as (
    select
        date
        , 'Intain' as protocol
        , lending_loans
    from {{ ref('ez_intain_metrics') }}
)

, mercado_bitcoin as (
    select
        date
        , 'Mercado Bitcoin' as protocol
        , lending_loans
    from {{ ref('ez_mercado_bitcoin_metrics') }}
)

select * from figr_heloc
union all
select * from tradable
union all
select * from truefi
union all
select * from pact
union all
select * from intain
union all
select * from mercado_bitcoin
union all
select * from maple
order by protocol, date desc
