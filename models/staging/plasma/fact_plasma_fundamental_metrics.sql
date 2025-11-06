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
    , base_fees as (
        select
            block_timestamp::date as date
            , sum((base_fee_per_gas * gas_used) / 1E18) as base_fees_native
        from {{ ref("fact_plasma_blocks") }}
        group by 1
    )


select
    date
    , txns
    , dau
    , fees_native
    , base_fees_native
    , fees_native - base_fees_native as priority_fees_native
    , fees_native * coalesce(price, 0.6) as fees
    , base_fees_native * coalesce(price, 0.6) as passive_revenue -- Base fees are burned 
    , (fees_native - base_fees_native) * coalesce(price, 0.6) as active_revenue -- Priority fees are paid to validators/stakers
from transactions
left join base_fees using (date)
left join prices using (date)
where date < to_date(sysdate())
