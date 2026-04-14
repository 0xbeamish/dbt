{{config(
    materialized="incremental",
    snowflake_warehouse="SQUADS",
    unique_key=["date", "user_authority"]
)}}

WITH
credits as (
    select
        block_timestamp
        , user_authority
        , amount as amount_raw
    from {{ref("fact_squads_usdc_drift_DepositRecord")}}
    where lower(direction) = 'deposit'
      and block_timestamp::date < to_date(sysdate())
      and block_timestamp::date < '2025-12-01'
)
, debits as (
    select
        block_timestamp
        , user_authority
        , -1 * amount as amount_raw
    from {{ref("fact_squads_usdc_drift_DepositRecord")}}
    where lower(direction) = 'withdraw'
      and block_timestamp::date < to_date(sysdate())
      and block_timestamp::date < '2025-12-01'
)
, credits_and_debits as (
   select
        block_timestamp
        , user_authority
        , amount_raw
   from credits
   union all
   select
        block_timestamp
        , user_authority
        , amount_raw
   from debits
)
, balances as (
    select
        block_timestamp
        , user_authority
        , sum(amount_raw) over (
            partition by user_authority order by block_timestamp
        ) as balance_raw
    from credits_and_debits
    -- after 2025-12-01 drift added user_token_amount_after which allows us to know the balance of and address
    -- after the transaction
    -- union all
    -- select
    --     block_timestamp
    --     , user_authority
    --     , user_token_amount_after
    -- from {{ref("fact_squads_usdc_drift_DepositRecord")}}
    -- where block_timestamp::date < to_date(sysdate())
    --   and block_timestamp::date >= '2025-12-01'
)
, dated_balances as (
    select
        block_timestamp::date as date
        , user_authority
        , balance_raw
    from balances
    qualify row_number() over (partition by user_authority, block_timestamp::date order by block_timestamp desc) = 1
)
, date_range as (
    select
        min(block_timestamp::date) as date
        , user_authority
    from {{ref("fact_squads_usdc_drift_DepositRecord")}}
    group by user_authority

    union all

    select
        dateadd(day, 1, date) as date
        , user_authority
    from date_range
    where date < dateadd(day, -1, to_date(sysdate()))
)
, historical_supply_by_address_balances as (
    select
        date
        , user_authority
        , coalesce(
            balance_raw,
            LAST_VALUE(dated_balances.balance_raw ignore nulls) over (
                partition by user_authority
                order by date
                rows between unbounded preceding and current row
            )
        )  as balance_raw
    from date_range
    left join dated_balances using (date, user_authority)
)
select
    date
    , user_authority
    , balance_raw / 1e6 as balance_native
    , balance_raw
from historical_supply_by_address_balances
-- We being to pull from the drift api after 12-01.
-- Pulling the data from the chain is not accurate and
-- is causing a lot of issues with the data.
where date < '2025-12-01'
{% if is_incremental() %}
    and date >= (select max(date) from {{this}})
{% endif %}
union all
select
    date
    , user_authority
    , sum(balance_native) as balance_native
    , sum(balance_raw) as balance_raw
from {{ref('fact_squads_balances_drift_api')}}
where date >= '2025-12-01' and date < to_date(sysdate())
{% if is_incremental() %}
    and date >= (select max(date) from {{this}})
{% endif %}
group by date, user_authority
