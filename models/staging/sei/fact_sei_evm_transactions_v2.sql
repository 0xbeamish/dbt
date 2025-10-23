{{
    config(
        materialized="incremental",
        unique_key="tx_hash",
        snowflake_warehouse="BAM_TRANSACTION_XLG",
        incremental_predicates = [
            "
                DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate()) OR
                DBT_INTERNAL_DEST.contract_last_updated_timestamp >= dateadd(day, -5, sysdate())
            "
        ]
    )
}}

with
    new_contracts as (
        select distinct
            address,
            contract.name,
            contract.chain,
            contract.artemis_category_id as category,
            contract.artemis_sub_category_id as sub_category,
            contract.artemis_application_id as app,
            contract.friendly_name,
            contract.last_updated
        from {{ ref("dim_all_addresses_labeled_silver") }} as contract
        where chain = 'sei'
    ),
    prices as ({{ get_coingecko_price_with_latest("sei-network") }}),
    transactions AS (
        select *
        from {{ source("sei_dune", "transactions") }} as t
        where
            1=1
        {% if is_incremental() %}
            -- this filter will only be applied on an incremental run
            and block_time
            >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    ),
    sei_transactions as (
        select
            hash_hex
            , success
            , block_time
            , date_trunc('day', block_time) raw_date
            , t.from_hex
            , (gas_used * gas_price) + coalesce(max_priority_fee_per_gas, 0) as tx_fee
            , ((gas_used * gas_price) + coalesce(max_priority_fee_per_gas, 0) * price) as evm_gas_usd
            , new_contracts.address as contract_address
            , new_contracts.name
            , new_contracts.app
            , new_contracts.friendly_name
            , new_contracts.sub_category
            , block_time as contract_last_updated_timestamp
            , case
                when t.data_hex = '0x' and t.value > 0
                then 'EOA'
                when new_contracts.category is not null
                then new_contracts.category
                else null
            end as category
            , CAST(current_timestamp() AS TIMESTAMP_NTZ) AS last_updated_timestamp
        from {{ source("sei_dune", "transactions") }} as t
        left join new_contracts on lower(t.to_hex) = lower(new_contracts.address)
        left join prices on raw_date = prices.date
        {% if is_incremental() %}
        where
            -- this filter will only be applied on an incremental run
            block_time
            >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

            or
            new_contracts.last_updated
            >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    )
    select 
        hash_hex as tx_hash,
        max(
            case 
                when success = TRUE
                then 'SUCCESS'
                else 'FAIL'
            end
        ) as status,
        max(block_time) as block_timestamp,
        max(raw_date) as raw_date,
        max(from_hex) as from_address,
        max(tx_fee) as tx_fee,
        max(evm_gas_usd) as gas_usd,
        'sei' as chain,
        max(contract_address) as contract_address,
        max(name) as name,
        max(app) as app,
        max(friendly_name) as friendly_name,
        max(sub_category) as sub_category,
        max(block_time) as inserted_timestamp,
        max(category) as category,
        null as user_type,
        null as address_life_span,
        null as cur_total_txns,
        null as cur_distinct_to_address_count,
        null as probability,
        null as engagement_type,
        null as balance_usd,
        null as native_token_balance,
        null as stablecoin_balance,
        max(last_updated_timestamp) as last_updated_timestamp,
        max(contract_last_updated_timestamp) AS contract_last_updated_timestamp
    from sei_transactions
    group by tx_hash
