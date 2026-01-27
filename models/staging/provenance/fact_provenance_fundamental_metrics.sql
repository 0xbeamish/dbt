{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}


with txns as (
    select 
        date
        , amount as txns
    from {{ ref("fact_provenance_txns") }}
)
, fees as (
    select 
        date
        , amount as chain_fees
    from {{ ref("fact_provenance_fees") }}
)
, dau as (
    select 
        date
        , amount as dau
    from {{ ref("fact_provenance_dau") }}
)
, volume as (
    select 
        date
        , amount as volume
    from {{ ref("fact_provenance_volume") }}
)
, loan_payments as (
    select 
        date
        , amount as loan_payments
    from {{ ref("fact_provenance_loan_payments") }}
)
, loan_disbursements as (
    select 
        date
        , amount as loan_disbursements
    from {{ ref("fact_provenance_loan_disbursements") }}
)
, loan_balance as (
    select 
        date
        , amount as loan_balance
    from {{ ref("fact_provenance_loan_balance") }}
)
, staked_native as (
    select 
        date
        , amount as staked_native
    from {{ ref("fact_provenance_staked_native") }}
)
, total_supply as (
    select 
        date
        , amount as total_supply
    from {{ ref("fact_provenance_total_supply") }}
)
, foundation_owned_supply as (
    select 
        date
        , amount as foundation_owned_supply
    from {{ ref("fact_provenance_foundation_supply") }}
)
, tvl as (
    select 
        date
        , amount as tvl
    from {{ ref("fact_provenance_tvl") }}
)
, trading_tvl as (
    select 
        date
        , amount as trading_tvl
    from {{ ref("fact_provenance_trading_tvl") }}
)
, circulating_supply as (
    select 
        date
        , amount as circulating_supply
    from {{ ref("fact_provenance_circulating_supply") }}
)

select
    date
    , txns
    , chain_fees
    , dau
    , volume
    , loan_payments
    , loan_disbursements
    , loan_balance
    , staked_native
    , trading_tvl
    , tvl
    , total_supply as max_supply_native
    , total_supply as total_supply_native
    , foundation_owned_supply as foundation_owned_supply_native
    , total_supply - foundation_owned_supply as outstanding_supply_native
    , outstanding_supply_native - circulating_supply as locked_tokens
    , circulating_supply as circulating_supply_native
from dau
left join txns using (date)
left join fees using (date)
left join volume using (date)
left join staked_native using (date)
left join total_supply using (date)
left join foundation_owned_supply using (date)
left join circulating_supply using (date)
left join tvl using (date)
left join trading_tvl using (date)
left join loan_payments using (date)
left join loan_disbursements using (date)
left join loan_balance using (date)
where date < to_date(sysdate())

