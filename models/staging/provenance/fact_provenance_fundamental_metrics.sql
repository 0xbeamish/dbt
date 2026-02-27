{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

with dau as (
    select
        date
        , dau
    from {{ ref("fact_provenance_dau") }}
)
, txns as (
    select
        date
        , txns
    from {{ ref("fact_provenance_txns") }}
)
, tvl as (
    select
        date
        , tvl
    from {{ ref("fact_provenance_tvl") }}
)
, chain_fees as (
    select
        date
        , fees as chain_fees
    from {{ ref("fact_provenance_chain_fees") }}
)
, figr_heloc as (
    select
        date
        , supply
        , account_count
        , structures_count
        , total_securitization
        , total_participation
        , total_warehoused
        , total_pools
        , total_unstructured
    from {{ ref("fact_provenance_figr_heloc") }}
)
, loan_balance as (
    select
        date
        , loan_balance
    from {{ ref("fact_provenance_loan_balance") }}
)
, loan_payments as (
    select
        date
        , loan_payments
    from {{ ref("fact_provenance_loan_payments") }}
)
, staked_native as (
    select
        date
        , staked_native
    from {{ ref("fact_provenance_staked_native") }}
)
, loan_disbursements as (
    select
        date
        , daily_disbursements_usd
    from {{ ref("fact_figure_loan_disbursements") }}
)
, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= (
        select min(date) from (
            select min(date) as date from dau
            union all
            select min(date) as date from txns
            union all
            select min(date) as date from tvl
            union all
            select min(date) as date from chain_fees
            union all
            select min(date) as date from figr_heloc
            union all
            select min(date) as date from loan_balance
            union all
            select min(date) as date from loan_payments
            union all
            select min(date) as date from staked_native
            union all
            select min(date) as date from loan_disbursements
        )
    )
    and date < to_date(sysdate())
)
select
    ds.date
    , dau.dau
    , txns.txns
    , tvl.tvl
    , chain_fees.chain_fees
    , loan_balance.loan_balance
    , loan_payments.loan_payments
    , staked_native.staked_native
    , figr_heloc.supply as figr_heloc_supply
    , figr_heloc.account_count as figr_heloc_account_count
    , figr_heloc.structures_count as figr_heloc_structures_count
    , figr_heloc.total_securitization as figr_heloc_total_securitization
    , figr_heloc.total_participation as figr_heloc_total_participation
    , figr_heloc.total_warehoused as figr_heloc_total_warehoused
    , figr_heloc.total_pools as figr_heloc_total_pools
    , figr_heloc.total_unstructured as figr_heloc_total_unstructured
    , loan_disbursements.daily_disbursements_usd as loan_disbursements
from date_spine ds
left join dau using (date)
left join txns using (date)
left join tvl using (date)
left join chain_fees using (date)
left join loan_balance using (date)
left join loan_payments using (date)
left join staked_native using (date)
left join figr_heloc using (date)
left join loan_disbursements using (date)
where ds.date < to_date(sysdate())
