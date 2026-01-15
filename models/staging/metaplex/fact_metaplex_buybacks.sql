{{ config(
    materialized = "incremental",
    snowflake_warehouse = "METAPLEX",
    unique_key = "date"
) }}

{% set buyback_wallet = 'E7Hzc1cQwx5BgJa8hJGVuDF2G2f2penLrhiKU6nU53gK' %}
{% set mplx_mint = 'METAewgxyPbgwsseH8T16a39CQ5VyVxZi9zXiDPY18m' %}

with mplx_token_accounts as (
    select distinct lower(account_address) as token_account
    from {{ ref('fact_solana_token_account_to_mint') }}
    where lower(owner) = lower('{{ buyback_wallet }}')
      and lower(mint) = lower('{{ mplx_mint }}')
),

daily_balances as (
    select
        block_timestamp::date as date,
        lower(address) as token_account,
        amount as balance_native
    from {{ ref('fact_solana_address_balances_by_token') }}
    where lower(address) in (select token_account from mplx_token_accounts)
      and lower(contract_address) = lower('{{ mplx_mint }}')
      and block_timestamp::date >= DATEADD('DAY', -5, SYSDATE())
      and block_timestamp::date < to_date(sysdate())
    qualify row_number() over (
        partition by block_timestamp::date, address
        order by block_timestamp desc
    ) = 1
),

date_account_spine as (
    select
        ds.date,
        ta.token_account
    from {{ ref('dim_date_spine') }} ds
    cross join mplx_token_accounts ta
    where ds.date >= (select DATE('2024-06-26'))
      and ds.date < to_date(sysdate())
),

forward_filled as (
    select
        das.date,
        das.token_account,
        last_value(db.balance_native ignore nulls) over (
            partition by das.token_account
            order by das.date
            rows between unbounded preceding and current row
        ) as balance_native
    from date_account_spine das
    left join daily_balances db
        on das.date = db.date
       and das.token_account = db.token_account
),

wallet_balances as (
    select
        date,
        coalesce(sum(balance_native), 0) as wallet_balance_native
    from forward_filled
    group by 1
),

buyback_events as (
    select
        date,
        case
            when wallet_balance_native > lag(wallet_balance_native) over (order by date)
            then wallet_balance_native - lag(wallet_balance_native) over (order by date)
            else 0
        end as buyback_native
    from wallet_balances
),

filtered_buybacks as (
    select date, buyback_native
    from buyback_events
    where buyback_native > 0
),

prices as (
    {{ get_coingecko_price_with_latest('metaplex') }}
)

select
    b.date,
    b.buyback_native,
    b.buyback_native * coalesce(p.price, 0) as buyback
from filtered_buybacks b
left join prices p
  on b.date = p.date
{% if is_incremental() %}
where b.date >= (select dateadd(day, -3, max(date)) from {{ this }})
{% endif %}
order by b.date desc
