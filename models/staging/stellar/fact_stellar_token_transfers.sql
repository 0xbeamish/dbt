{{ config(
    materialized="incremental",
    unique_key="unique_id",
    snowflake_warehouse="STELLAR",
    pre_hook=[
        "{{ refresh_iceberg_table('fact_stellar_token_transfers_bigquery_iceberg') }}",
        "{{ create_iceberg_table('fact_stellar_token_transfers_bigquery_iceberg') }}",
        "{{ refresh_iceberg_table_execute('fact_stellar_token_transfers_bigquery_iceberg') }}"
    ]
) }}

with
    prices as ({{get_multiple_coingecko_price_with_latest("stellar")}})
    , contract_addresses as (
        select
            distinct
            contract_address,
            symbol,
            decimals
        from prices
    ), token_transfers as (
        select
            iceberg.closed_at::timestamp_ntz AS block_timestamp
            , iceberg.ledger_sequence as block_number
            , iceberg.transaction_hash as transaction_hash
            , iceberg.transaction_id as transaction_index
            , iceberg.operation_id as event_index
            , concat(iceberg.asset_code, '-', iceberg.asset_issuer) as contract_address
            , iceberg.event_topic as event_type
            , iceberg.from_address as from_address
            , iceberg.to_address as to_address
            , iceberg.amount_raw::number(38,0) as amount_raw
            , iceberg.unique_key as unique_id
        from {{ source("PC_DBT_DB", "fact_stellar_token_transfers_bigquery_iceberg") }} iceberg
        {% if is_incremental() %}
            where iceberg.closed_at::timestamp_ntz >= (
                select dateadd('day', -3, max(block_timestamp))
                from {{ this }}
            )
        {% endif %}
    )
select
    block_timestamp
    , block_number
    , transaction_hash
    , transaction_index
    , event_index
    , event_type
    , token_transfers.contract_address
    , from_address
    , to_address
    , amount_raw
    , amount_raw / pow(10, contract_addresses.decimals) as amount_native
    , amount_native * prices.price as amount
    , prices.price as price
    , unique_id
from token_transfers
left join prices
    on token_transfers.block_timestamp::date = prices.date
    and lower(token_transfers.contract_address) = lower(prices.contract_address)
left join contract_addresses
    on lower(token_transfers.contract_address) = lower(contract_addresses.contract_address)
where amount_raw > 0
and (from_address is not null or to_address is not null)
qualify row_number() over (partition by transaction_hash, transaction_index, event_index, token_transfers.contract_address, to_address, from_address, amount_raw order by unique_id desc) = 1