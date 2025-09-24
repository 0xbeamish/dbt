{{ config(materialized="table", snowflake_warehouse="PLASMA") }}

with
    prices as ({{ get_coingecko_price_with_latest("plasma") }})
    , transactions as (
        select
            block_timestamp::date as date
            , count(*) as txns
            , count(distinct from_address) as dau   
            , sum((receipt_gas_used * gas_price) / 1E18) as fees_native
        from {{ ref("fact_plasma_transactions") }}
        group by 1
    )


select
    date
    , txns
    , dau
    , fees_native
    , fees_native * coalesce(price, 0.6) as fees
from transactions
left join prices using (date)
where date < to_date(sysdate())
