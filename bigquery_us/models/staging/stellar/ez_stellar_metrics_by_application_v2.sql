{{ config(materialized="incremental", unique_key=["date", "app"], tags=["stellar", "bitcoin-data"]) }}

{% set max_date = get_max_timestamp(this, "date") %}

with
    min_date as (
        select
            min(date(date_trunc(closed_at, day))) as start_date, IF(type = 0, account, op_source_account) as from_address, app
        from {{ source("CRYPTO_STELLAR", "enriched_history_operations") }} a
        left join {{ ref("fact_stellar_soroban_transactions_v2") }} b
            on a.op_id = b.op_id
        WHERE
            a.successful = true
        group by from_address, app
    ),
    new_users as (
        select count(distinct from_address) as new_users, start_date, app
        from min_date
        group by start_date, app
    ),
    transactions_and_fees as (
        select
            date(date_trunc(closed_at, day)) as date,
            if(app is null, 'Unlabeled', cast(app as string)) as app,
            countif(inclusion_fee_charged = 0) as classic_txns,
            countif(inclusion_fee_charged <> 0) as soroban_txns,
            sum(fee_charged / 1e7) as daily_fees,  -- Total fees
            sum(resource_fee / 1e7) as daily_resource_fees,  -- Fees less Soroban inclusion fees
            MAX(friendly_name) AS friendly_name,
            MAX(category) AS category,
            MAX(sub_category) AS sub_category
        from {{ source("CRYPTO_STELLAR", "history_transactions") }} a
        left join {{ ref("fact_stellar_soroban_transactions_v2") }} b
            on a.id = b.transaction_id
        where successful = true
        {% if is_incremental() %}
            and date(date_trunc(a.closed_at, day)) >= date_sub('{{ max_date }}', interval 5 day)
        {% endif %}
        group by 1, 2
    ),
    dau_and_operations as (
        select
            date(date_trunc(closed_at, day)) as date,
            app,
            COUNT(DISTINCT IF(type = 0, account, op_source_account)) as dau,
            count(*) as operations
        from {{ source("CRYPTO_STELLAR", "enriched_history_operations") }} a
        left join {{ ref("fact_stellar_soroban_transactions_v2") }} b
            on a.op_id = b.op_id
        WHERE
            a.successful = true
        {% if is_incremental() %}
            and date(date_trunc(a.closed_at, day)) >= date_sub('{{ max_date }}', interval 5 day)
        {% endif %}
        group by 1, 2
    )
select
    -- ommitting ledgers_closed, assets deployed, and classic transactions
    transactions_and_fees.date,
    'stellar' as chain,
    transactions_and_fees.app,
    transactions_and_fees.category,
    transactions_and_fees.sub_category,
    transactions_and_fees.friendly_name,
    transactions_and_fees.classic_txns,
    transactions_and_fees.soroban_txns,
    transactions_and_fees.daily_fees,
    transactions_and_fees.daily_resource_fees,
    dau_and_operations.operations,
    dau_and_operations.dau,
    new_users.new_users,
    dau_and_operations.dau - new_users.new_users as returning_users,
    null as low_sleep_users,
    null as high_sleep_users,
    null as sybil_users,
    null as non_sybil_users
from transactions_and_fees
left join dau_and_operations
    on transactions_and_fees.date = dau_and_operations.date
    and cast(transactions_and_fees.app as string) = cast(dau_and_operations.app as string)
left join new_users
    on transactions_and_fees.date = new_users.start_date
    and cast(transactions_and_fees.app as string) = cast(new_users.app as string)
where transactions_and_fees.date < current_date()
