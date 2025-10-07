{{
    config(
        materialized="table",
        snowflake_warehouse="ACALA",
    )
}}

with address_activity as (
    select distinct
        date(timestamp) as date,
        signer_id::string as address_id
    from {{ ref("fact_acala_transactions") }}
    where signer_id is not null

    union

    select distinct
        date(timestamp) as date,
        signer::string as address_id
    from {{ ref("fact_acala_evm_transactions") }}
    where signer is not null
)
, dates as (
    select distinct date
    from address_activity
)
, rolling_mau as (
    select
        d.date,
        count(distinct a.address_id) as mau
    from dates d
    join address_activity a
      on a.date between dateadd(day, -29, d.date) and d.date
    group by d.date
)
, rolling_wau as (
    select
        d.date,
        count(distinct a.address_id) as wau
    from dates d
    join address_activity a
      on a.date between dateadd(day, -6, d.date) and d.date
    group by d.date
)
, evm_transactions as (
    select
        date(timestamp) as date,
        count(*) as txns,
        count(distinct signer) as daa
    from {{ ref("fact_acala_evm_transactions") }}
    group by 1
)
, parity_transactions as (
    select
        date(timestamp) as date,
        count(*) as txns,
        count(distinct signer_id) as daa,
        sum(fees_native) as fees_native,
        sum(fees_usd) as fees_usd
    from {{ ref("fact_acala_transactions") }}
    where signer_id is not null
    group by 1
)
select
    d.date,
    'acala' as chain,
    coalesce(p.txns, 0) + coalesce(e.txns, 0) as txns,
    coalesce(p.daa, 0) + coalesce(e.daa, 0) as daa,
    coalesce(m.mau, 0) as mau,
    coalesce(w.wau, 0) as wau,
    coalesce(p.fees_native, 0) as fees_native,
    coalesce(p.fees_usd, 0) as fees_usd
from dates d
left join parity_transactions p on p.date = d.date
left join evm_transactions e on e.date = d.date
left join rolling_mau m on m.date = d.date
left join rolling_wau w on w.date = d.date
where d.date < to_date(sysdate())
order by d.date
