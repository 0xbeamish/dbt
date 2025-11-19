{{ config(
    materialized="table",
    snowflake_warehouse="KINETIQ"
) }}

with khype_events as (
    select
        block_timestamp::date as event_date,
        lower('0x' || substr(topics[1], 27, 40)) as from_address,
        lower('0x' || substr(topics[2], 27, 40)) as to_address
    from (
        select
            block_timestamp,
            topics,
            topic_zero,
            contract_address,
            transaction_hash,
            event_index,
            row_number() over (
                partition by transaction_hash, event_index
                order by block_timestamp desc
            ) as rn
        from {{ ref('fact_hyperevm_events') }}
        where lower(contract_address) = '0xfd739d4e423301ce9385c1fb8850539d657c296d'
          and topic_zero = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
    )
    where rn = 1
),
addresses as (
    select
        event_date,
        from_address as wallet_address,
        'sender' as role
    from khype_events
    where from_address is not null
      and from_address <> '0x0000000000000000000000000000000000000000'
    union all
    select
        event_date,
        to_address as wallet_address,
        'receiver' as role
    from khype_events
    where to_address is not null
      and to_address <> '0x0000000000000000000000000000000000000000'
),
daily as (
    select
        event_date,
        count(distinct wallet_address) as daily_active_users,
        count(distinct case when role = 'sender' then wallet_address end) as sending_users,
        count(distinct case when role = 'receiver' then wallet_address end) as receiving_users
    from addresses
    group by 1
)

select
    event_date,
    daily_active_users,
    sending_users,
    receiving_users
from daily
order by event_date

