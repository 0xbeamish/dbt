{{ config(
    materialized="table",
    snowflake_warehouse="KINETIQ"
) }}

with khype_events as (
    select
        block_timestamp::date as event_date,
        transaction_hash,
        event_index
    from (
        select
            block_timestamp,
            transaction_hash,
            event_index,
            row_number() over (
                partition by transaction_hash, event_index
                order by block_timestamp desc
            ) as rn
        from {{ ref('fact_hyperevm_events') }}
        where lower(contract_address) = '0xfd739d4e423301ce9385c1fb8850539d657c296d'
    )
    where rn = 1
),
daily as (
    select
        event_date,
        count(distinct transaction_hash) as total_transactions
    from khype_events
    group by 1
)

select
    event_date,
    total_transactions
from daily
order by event_date

