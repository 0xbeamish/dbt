{{ config(materialized="incremental", unique_key="tx_hash", tags=["sui", "bitcoin-data"]) }}

{% set max_timestamp = get_max_timestamp(this, "block_timestamp") %}
{% set last_updated_timestamp = get_max_timestamp(this, "last_updated_timestamp") %}
{% set is_saturday = run_started_at.strftime('%A') == 'Saturday' %}

with
    contracts as (
        select *
        from {{ source("SUI_SNOWFLAKE", "sui_contracts_v2") }}
    ),
    prices as (
        select date as date, shifted_token_price_usd as price
        from {{ source("PRICES", "coingecko_daily_prices") }}
        where coingecko_id = 'sui'
    ),
    transactions_cte as (
        select
            transaction_digest as tx_hash,
            timestamp_millis(timestamp_ms) as block_timestamp,
            date(timestamp_trunc(timestamp_millis(timestamp_ms), day)) as raw_date,
            transaction_count,
            transfers,
            (
                SELECT JSON_VALUE(cmd, '$.MoveCall.package')
                FROM UNNEST(JSON_QUERY_ARRAY(
                    transaction_json,
                    '$.data[0].intent_message.value.V1.kind.ProgrammableTransaction.commands'
                )) AS cmd WITH OFFSET off
                WHERE JSON_VALUE(cmd, '$.MoveCall.package') IS NOT NULL
                ORDER BY off
                LIMIT 1
            ) AS package,
            sender,
            (total_gas_cost + storage_cost - storage_rebate) / 10e8 as tx_fee,
            (non_refundable_storage_fee + storage_cost - storage_rebate)
            / 10e8 as native_revenue,
            execution_success as status,
            'sui' as chain
        from {{ source("SUI_BIGQUERY", "TRANSACTION") }}
        where
            date(timestamp_trunc(timestamp_millis(timestamp_ms), day)) < current_date()
            {% if is_incremental() and not is_saturday %}
                and (timestamp_millis(timestamp_ms)
                 >= timestamp_sub('{{ max_timestamp }}', interval 5 day))
            {% endif %}
    ),
    sui_transactions as (
        select
            tx_hash,
            max(transaction_count) as transaction_count,
            max(transfers) as transfers,
            max(block_timestamp) as block_timestamp,
            max(raw_date) as raw_date,
            max(sender) as sender,
            max(tx_fee) as tx_fee,
            max(native_revenue) as native_revenue,
            max(package) as package,
            max(chain) as chain,
            max(status) as status
        from transactions_cte
        group by tx_hash
    )
select
    sui_transactions.tx_hash,
    sui_transactions.block_timestamp,
    sui_transactions.raw_date,
    sui_transactions.sender as from_address,
    sui_transactions.tx_fee,
    sui_transactions.native_revenue,
    sui_transactions.tx_fee * prices.price as gas_usd,
    sui_transactions.native_revenue * prices.price as revenue,
    sui_transactions.package,
    sui_transactions.chain,
    sui_transactions.status,
    contracts.name as name,
    contracts.app as app,
    contracts.friendly_name as friendly_name,
    contracts.sub_category as sub_category,
    case
        when
            sui_transactions.package is null and transaction_count = 2 and transfers = 1
        then 'EOA'
        else contracts.category
    end as category,
    CAST(CURRENT_TIMESTAMP() AS DATETIME) AS last_updated_timestamp
from sui_transactions
left join prices on sui_transactions.raw_date = prices.date
left join contracts on lower(cast(sui_transactions.package as string)) = lower(cast(contracts.address as string))
where sui_transactions.raw_date < current_date()
{% if is_incremental() and not is_saturday %}
    and (block_timestamp
    >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
    or contracts.last_updated
        >= timestamp_sub('{{ last_updated_timestamp }}', interval 5 day))
{% endif %}
