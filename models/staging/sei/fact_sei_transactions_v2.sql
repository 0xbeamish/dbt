{{
    config(
        materialized="incremental",
        unique_key="tx_hash",
        snowflake_warehouse="SEI_LG",
        incremental_predicates = [
            "
                DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -5, sysdate()) OR
                DBT_INTERNAL_DEST.contract_last_updated_timestamp >= dateadd(day, -5, sysdate())
            "
        ]
    )
}}
WITH transaction_data as (
    SELECT
        tx_hash,
        status = 'SUCCESS' as success,
        block_timestamp,
        raw_date,
        from_address,
        tx_fee,
        gas_usd,
        contract_address,
        name,
        app,
        friendly_name,
        sub_category,
        inserted_timestamp,
        category,
        user_type,
        address_life_span,
        cur_total_txns,
        cur_distinct_to_address_count,
        probability,
        engagement_type,
        balance_usd,
        native_token_balance,
        stablecoin_balance,
        account_abstraction_sca,
        last_updated_timestamp,
        contract_last_updated_timestamp
    FROM {{ ref("fact_sei_evm_transactions_v2") }}
    {% if is_incremental() %}
    where
        -- this filter will only be applied on an incremental run
        inserted_timestamp
        >= (select dateadd('day', -3, max(inserted_timestamp)) from {{ this }})
        or
        last_updated_timestamp
        >= (select dateadd('day', -3, max(last_updated_timestamp)) from {{ this }})
    {% endif %}
    UNION ALL
    SELECT
        tx_hash,
        success,
        block_timestamp,
        raw_date,
        signer as from_address,
        tx_fee,
        gas_usd,
        contract_address,
        name,
        app,
        friendly_name,
        sub_category,
        inserted_timestamp,
        category,
        user_type,
        address_life_span,
        cur_total_txns,
        cur_distinct_to_address_count,
        probability,
        engagement_type,
        balance_usd,
        native_token_balance,
        stablecoin_balance,
        NULL as account_abstraction_sca,
        last_updated_timestamp,
        contract_last_updated_timestamp
    FROM {{ ref("fact_sei_wasm_transactions_v2") }}
    {% if is_incremental() %}
    where
        -- this filter will only be applied on an incremental run
        inserted_timestamp
        >= (select dateadd('day', -3, max(inserted_timestamp)) from {{ this }})
        or
        last_updated_timestamp
        >= (select dateadd('day', -3, max(last_updated_timestamp)) from {{ this }})
    {% endif %}
)
, chain_median_txn_fee as (
    select
        raw_date
        , percentile_cont(0.5) within group (order by tx_fee) as chain_median_txn_fee
        , percentile_cont(0.5) within group (order by gas_usd) as chain_median_gas_usd
    from transaction_data
    group by raw_date
)
SELECT
    tx_hash,
    max(success) as success,
    max(block_timestamp) as block_timestamp,
    max(transaction_data.raw_date) as raw_date,
    max(from_address) as from_address,
    max(tx_fee) as tx_fee,
    max(chain_median_txn_fee) as chain_median_txn_fee,
    max(chain_median_gas_usd) as chain_median_gas_usd,
    max(gas_usd) as gas_usd,
    'sei' as chain,
    max(contract_address) as contract_address,
    max(name) as name,
    max(app) as app,
    max(friendly_name) as friendly_name,
    max(sub_category) as sub_category,
    max(inserted_timestamp) as inserted_timestamp,
    max(category) as category,
    max(user_type) as user_type,
    max(address_life_span) as address_life_span,
    max(cur_total_txns) as cur_total_txns,
    max(cur_distinct_to_address_count) as cur_distinct_to_address_count,
    max(probability) as probability,
    max(engagement_type) as engagement_type,
    max(balance_usd) as balance_usd,
    max(native_token_balance) as native_token_balance,
    max(stablecoin_balance) as stablecoin_balance,
    max(account_abstraction_sca) as account_abstraction_sca,
    max(last_updated_timestamp) as last_updated_timestamp,
    max(contract_last_updated_timestamp) as contract_last_updated_timestamp
FROM transaction_data
LEFT JOIN chain_median_txn_fee ON transaction_data.raw_date = chain_median_txn_fee.raw_date
WHERE block_timestamp <= date_trunc('day', sysdate())
GROUP BY tx_hash
