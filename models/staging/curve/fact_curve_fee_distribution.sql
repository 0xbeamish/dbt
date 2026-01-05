{{
    config(
        materialized="table",
        unique_key="date",
        snowflake_warehouse="CURVE"
    )
}}

with
    fee_distributor_transfers as (
        select
            trunc(block_timestamp, 'day') as date,
            block_timestamp,
            tx_hash,
            from_address,
            to_address,
            contract_address as token_address,
            amount,
            symbol
        from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        where
            to_address in (
                lower('0xA464e6DCda8AC41e03616F95f4BC98a13b8922Dc'), -- 3CRV distributor
                lower('0xD16d5eC345Dd86Fb63C6a9C43c517210F1027914')  -- crvUSD distributor
            )
            and symbol in ('crvUSD', '3CRV')
    )

select
    date,
    sum(amount) as revenue_native
from fee_distributor_transfers
where date < to_date(sysdate())
group by date
order by date desc