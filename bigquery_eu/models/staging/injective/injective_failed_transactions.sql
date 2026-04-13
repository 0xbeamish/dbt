{{ config(materialized="incremental", unique_key="tx_id") }}

{% set max_timestamp = get_max_timestamp(this, "block_timestamp") %}

with
    prices as (
        select date as date, shifted_token_price_usd as price
        from {{ source("INJECTIVE", "coingecko_daily_prices") }}
        where coingecko_id = 'injective-protocol'
    ),
    failed_transactions as (
        select
            block_height,
            tx_id,
            tx_index,
            gas_used,
            gas_wanted,
            date(date_trunc(ingestion_timestamp, day)) as date
        from {{ source("INJECTIVE_NUMIA", "injective_transactions") }}
        where
            (
                regexp_contains(tx_log_message, '^failed to execute message')
                or regexp_contains(tx_log_message, '^out of gas')
            )
            {% if is_incremental() %}
                and ingestion_timestamp
                >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
            {% endif %}
    ),
    messages as (
        select *
        from {{ source("INJECTIVE_NUMIA", "injective_message_events") }}
        where
            event_type in ('tx', 'message')
            {% if is_incremental() %}
                and block_timestamp
                >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
            {% endif %}
    ),
    joined as (
        select
            tx_id,
            max(block_timestamp) as block_timestamp,
            max(failed_transactions.block_height) as block_height,
            max(failed_transactions.tx_index) as tx_index,
            max(gas_used) as gas_used,
            max(gas_wanted) as gas_wanted,
            max(date) as date,
            max(
                case
                    when event_type like 'tx'
                    then json_extract_scalar(event_attributes, '$.fee_payer')
                    when event_type like 'message'
                    then json_extract_scalar(event_attributes, '$.sender')
                end
            ) as from_address
        from failed_transactions
        left join messages on failed_transactions.tx_id = messages.tx_hash
        group by 1
    )
select
    block_height,
    block_timestamp,
    date(block_timestamp) as raw_date,
    tx_id,
    tx_index,
    from_address,
    gas_used,
    gas_wanted,
    gas_used / 1e18 as tx_fee,
    (gas_used / 1e18 * price) as gas_usd
from joined
left join prices on joined.date = prices.date
