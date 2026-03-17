{{ config(materialized="table", snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL')) }}

with
    transactions as (
        select
            block_timestamp::date as date
            , count(*) as txns
            , count(distinct from_address) as dau
            , sum((receipt_gas_used * gas_price) / 1e18) as fees_native
        from {{ ref("fact_tempo_transactions") }}
        group by 1
    )
    , base_fees as (
        select
            block_timestamp::date as date
            , sum((base_fee_per_gas * gas_used) / 1e18) as base_fees_native
        from {{ ref("fact_tempo_blocks") }}
        group by 1
    )

select
    date
    , txns
    , dau
    , fees_native
    , base_fees_native
    , fees_native - base_fees_native as priority_fees_native
from transactions
left join base_fees using (date)
where date < to_date(sysdate())
