-- This table was originally generated from the get_fundamental_data_for_chain macro,
-- but due to long computation times, it was moved to a dedicated fact table and
-- made incremental to significantly improve performance.
--
-- IMPORTANT: This table depends on fact_sei_evm_transactions_v2 and NOT
-- fact_sei_transactions_v2. The latter includes WASM transaction
-- data, which we exclude from metrics calculations as it massively bloats the data.

{{ config(materialized="incremental", unique_key=["date"], snowflake_warehouse="SEI_LG") }}

with
    -- Get new users count per day from the incremental table
    new_users as (
        select
            count(distinct from_address) as new_users,
            first_seen_date as start_date
        from {{ ref('fact_sei_new_users') }}
        {% if is_incremental() %}
            where first_seen_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        group by first_seen_date
    ),
    bot as (
        select
            raw_date::date as raw_date,
            count(distinct from_address) as low_sleep_users,
            count(*) as tx_n
        from {{ ref('fact_sei_evm_transactions_v2') }}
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
        from {{ ref('fact_sei_evm_transactions_v2') }}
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
        from {{ ref('fact_sei_evm_transactions_v2') }} as t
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
        from {{ ref('fact_sei_evm_transactions_v2') }}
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