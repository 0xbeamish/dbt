{{ 
    config(
        materialized="incremental",
        tags=["stellar", "bitcoin-data"],
        unique_key="date"
    )
}}

{% set max_date = get_max_timestamp(this, "date") %}

with
    min_date as (
        select
            min(date(date_trunc(closed_at, day))) as start_date, IF(type = 0, account, op_source_account) as from_address
        from {{ source("CRYPTO_STELLAR", "enriched_history_operations") }}
        WHERE
            successful = true
        group by from_address
    ),
    new_users as (
        select count(distinct from_address) as new_users, start_date
        from min_date
        group by start_date
    ),
    transactions_and_fees as (
        select
            date(date_trunc(closed_at, day)) as date,
            countif(inclusion_fee_charged = 0) as classic_txns,
            countif(inclusion_fee_charged <> 0) as soroban_txns,
            sum(fee_charged / 1e7) as daily_fees,  -- Total fees
            sum(resource_fee / 1e7) as daily_resource_fees  -- Fees less Soroban inclusion fees
        from {{ source("CRYPTO_STELLAR", "history_transactions") }}
        where successful = true
        {% if is_incremental() %}
            and date(date_trunc(closed_at, day)) >= date_sub('{{ max_date }}', interval 5 day)
        {% endif %}
        group by 1
    ),
    assets_deployed as (
        select date(date_trunc(closed_at, day)) as date, count(*) as assets_deployed
        from {{ source("CRYPTO_STELLAR", "history_assets_staging") }}
        {% if is_incremental() %}
        where date(date_trunc(closed_at, day)) >= date_sub('{{ max_date }}', interval 5 day)
        {% endif %}
        group by 1
    ),
    dau_and_operations as (
        select
            date(date_trunc(closed_at, day)) as date,
            COUNT(DISTINCT IF(type = 0, account, op_source_account)) AS dau,
            count(*) as operations
        from {{ source("CRYPTO_STELLAR", "enriched_history_operations") }}
        where successful = true
        {% if is_incremental() %}
            and date(date_trunc(closed_at, day)) >= date_sub('{{ max_date }}', interval 5 day)
        {% endif %}
        group by 1
    ),
    daily_active_contracts as (
        select
            date(date_trunc(closed_at, day)) as date,
            count(distinct contract_id) as active_contracts
        from {{ source("CRYPTO_STELLAR", "history_contract_events") }}
        where successful = true
        {% if is_incremental() %}
            and date(date_trunc(closed_at, day)) >= date_sub('{{ max_date }}', interval 5 day)
        {% endif %}
        group by 1
    ),
    ledgers_closed as (
        select date(date_trunc(closed_at, day)) as date, count(*) as ledgers_closed
        from {{ source("CRYPTO_STELLAR", "history_ledgers") }}
        {% if is_incremental() %}
        where date(date_trunc(closed_at, day)) >= date_sub('{{ max_date }}', interval 5 day)
        {% endif %}
        group by 1
    ),
    rolling_active_addresses as (
        select date, mau, wau from {{ ref("fact_stellar_rolling_addresses") }}
    )
select
    transactions_and_fees.date,
    'stellar' as chain,
    transactions_and_fees.classic_txns,
    transactions_and_fees.soroban_txns,
    transactions_and_fees.daily_fees,
    transactions_and_fees.daily_resource_fees,
    assets_deployed.assets_deployed,
    dau_and_operations.operations,
    daily_active_contracts.active_contracts,
    dau_and_operations.dau,
    rolling_active_addresses.wau,
    rolling_active_addresses.mau,
    ledgers_closed.ledgers_closed,
    new_users.new_users,
    dau_and_operations.dau - new_users.new_users as returning_users,
    null as low_sleep_users,
    null as high_sleep_users,
    null as sybil_users,
    null as non_sybil_users
from transactions_and_fees
left join assets_deployed on transactions_and_fees.date = assets_deployed.date
left join dau_and_operations on transactions_and_fees.date = dau_and_operations.date
left join daily_active_contracts on transactions_and_fees.date = daily_active_contracts.date
left join ledgers_closed on transactions_and_fees.date = ledgers_closed.date
left join
    rolling_active_addresses
    on transactions_and_fees.date = rolling_active_addresses.date
left join new_users on transactions_and_fees.date = new_users.start_date
where transactions_and_fees.date < current_date()
