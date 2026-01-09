{{ config(materialized="incremental", unique_key=["date"], snowflake_warehouse="SEI_LG") }}

with
    -- min_date scans full history to correctly identify first appearance of each user
    min_date as (
        select min(block_timestamp) as start_timestamp, from_address
        from {{ ref('fact_sei_transactions_v2') }}
        where block_timestamp < to_date(sysdate())
        group by from_address
    ),
    new_users as (
        select
            count(distinct from_address) as new_users,
            start_timestamp::date as start_date
        from min_date
        group by start_date
    ),
    bot as (
        select
            raw_date::date as raw_date,
            count(distinct from_address) as low_sleep_users,
            count(*) as tx_n
        from {{ ref('fact_sei_transactions_v2') }}
        where user_type = 'LOW_SLEEP'
        and raw_date::date < to_date(sysdate())
        {% if is_incremental() %}
            and raw_date::date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        group by user_type, raw_date
    ),
    sybil as (
        select
            raw_date::date as raw_date,
            engagement_type,
            count(distinct from_address) as sybil_users,
            count(*) as tx_n
        from {{ ref('fact_sei_transactions_v2') }}
        where engagement_type = 'sybil'
        and raw_date::date < to_date(sysdate())
        {% if is_incremental() %}
            and raw_date::date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        group by engagement_type, raw_date
    ),
    chain_agg as (
        select
            raw_date::date as date,
            max(chain) as chain,
            sum(tx_fee) as fees_native,
            sum(gas_usd) fees,
            count(distinct tx_hash) txns,
            sum(gas_usd) / count(distinct tx_hash) as avg_txn_fee,
            count(distinct from_address) dau,
            median(case when gas_usd is not null and gas_usd > 0 then gas_usd else null end) as median_txn_fee
        from {{ ref('fact_sei_transactions_v2') }} as t
        where raw_date::date < to_date(sysdate())
        {% if is_incremental() %}
            and raw_date::date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        group by t.raw_date
    ),
    users_over_100 as (
        select
            count(distinct from_address) as dau_over_100,
            raw_date as balance_date
        from {{ ref('fact_sei_transactions_v2') }}
        where balance_usd >= 100
        and raw_date < to_date(sysdate())
        {% if is_incremental() %}
            and raw_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        group by raw_date
    )
select
    date,
    chain,
    txns,
    dau,
    fees_native,
    fees,
    avg_txn_fee,
    median_txn_fee,
    (dau - new_users) as returning_users,
    new_users,
    low_sleep_users,
    (dau - low_sleep_users) as high_sleep_users,
    sybil_users,
    (dau - sybil_users) as non_sybil_users,
    dau_over_100
from chain_agg
left join new_users on date = new_users.start_date
left join bot on date = bot.raw_date
left join sybil on date = sybil.raw_date
left join users_over_100 on date = users_over_100.balance_date