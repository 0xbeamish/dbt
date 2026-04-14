{{ config(materialized="incremental", unique_key=["date", "contract_address"], tags=["stellar", "bitcoin-data"]) }}

{% set max_date = get_max_timestamp(this, "date") %}

with
    transactions_and_fees as (
        select
            date(date_trunc(closed_at, day)) as date,
            contract_id,
            countif(inclusion_fee_charged = 0) as classic_txns,
            countif(inclusion_fee_charged <> 0) as soroban_txns,
            sum(fee_charged / 1e7) as daily_fees,  -- Total fees
            sum(resource_fee / 1e7) as daily_resource_fees,  -- Fees less Soroban inclusion fees
            MAX(app) AS app,
            MAX(category) AS category,
            MAX(friendly_name) AS friendly_name,
            MAX(name) AS name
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
            a.contract_id,
            COUNT(DISTINCT IF(type = 0, account, op_source_account)) AS dau,
            count(*) as operations
        from {{ source("CRYPTO_STELLAR", "enriched_history_operations") }} a
        left join {{ ref("fact_stellar_soroban_transactions_v2") }} b
            on a.op_id = b.op_id
        where successful = true
        {% if is_incremental() %}
            and date(date_trunc(a.closed_at, day)) >= date_sub('{{ max_date }}', interval 5 day)
        {% endif %}
        group by 1, 2
    )
select
    -- ommitting ledgers_closed, assets deployed, and classic transactions
    transactions_and_fees.date,
    'stellar' as chain,
    if(transactions_and_fees.contract_id is null, 'Unlabeled', transactions_and_fees.contract_id) as contract_address,
    transactions_and_fees.app,
    transactions_and_fees.category,
    transactions_and_fees.friendly_name,
    transactions_and_fees.name,
    transactions_and_fees.classic_txns,
    transactions_and_fees.soroban_txns,
    transactions_and_fees.daily_fees,
    transactions_and_fees.daily_resource_fees,
    dau_and_operations.operations,
    dau_and_operations.dau
from transactions_and_fees
left join dau_and_operations
    on transactions_and_fees.date = dau_and_operations.date
    and transactions_and_fees.contract_id = dau_and_operations.contract_id
where transactions_and_fees.date < current_date()
