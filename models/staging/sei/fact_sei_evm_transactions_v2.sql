{{
    config(
        materialized="incremental",
        unique_key="tx_hash",
        snowflake_warehouse="BAM_TRANSACTION_XLG",
        incremental_predicates = [
            "
                DBT_INTERNAL_DEST.block_timestamp >= dateadd(day, -3, sysdate())
                OR DBT_INTERNAL_DEST.contract_address IN (
                    SELECT address FROM PC_DBT_DB.PROD.DIM_ALL_ADDRESSES_LABELED_SILVER
                    WHERE chain = 'sei' AND last_updated >= dateadd(day, -3, sysdate())
                )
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
    sei_account_abstraction_contracts as (
        SELECT
            tx_hash_hex,
            contract_address_hex,                                    -- this is the 2nd log's contract
            '0x' || RIGHT(FIRST_VALUE(topic2_hex) OVER (
                PARTITION BY tx_hash_hex
                ORDER BY index DESC
            ), 40) AS topic2_hex                                     -- topic2 from the *last* log in the tx
        FROM {{ source("sei_dune", "logs") }}
        {% if is_incremental() %}
            -- this filter will only be applied on an incremental run
            where block_time
            >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
        QUALIFY
            ROW_NUMBER() OVER (
                PARTITION BY tx_hash_hex
                ORDER BY index
            ) = 2                                                    -- this is assuming that the second log is the actual contract address we need to grab for this transaction
            AND FIRST_VALUE(contract_address_hex) OVER (
                PARTITION BY tx_hash_hex
                ORDER BY index
            ) = lower('0x5FF137D4b0FDCD49DcA30c7CF57E578a026d2789') -- this is the account abstraction entrypoint for sei
    ),
    sei_transactions as (
        select
            hash_hex
            , success
            , block_time
            -- Convert to UTC before truncating to ensure raw_date is in UTC
            , date_trunc('day', convert_timezone('UTC', block_time))::date raw_date
            , t.from_hex
            , aa.topic2_hex as account_abstraction_sca
            , (gas_used * coalesce(gas_price, max_fee_per_gas)) / 1e18 AS tx_fee
            , ((gas_used * coalesce(gas_price, max_fee_per_gas)) / 1e18) * price AS evm_gas_usd
            , coalesce(nc_aa.address, to_hex) as contract_address
            , coalesce(nc_direct.name, nc_aa.name) as name
            , coalesce(nc_direct.app, nc_aa.app) as app
            , coalesce(nc_direct.friendly_name, nc_aa.friendly_name) as friendly_name
            , coalesce(nc_direct.sub_category, nc_aa.sub_category) as sub_category
            , block_time as contract_last_updated_timestamp
            -- Priority: Use labeled category first, then fallback to EOA detection.
            -- This ensures apps with proper labels (e.g., gaming) don't get overridden
            -- by the EOA heuristic when transactions have empty data and value > 0.
            , case
                when coalesce(nc_direct.category, nc_aa.category) is not null
                then coalesce(nc_direct.category, nc_aa.category)
                when t.data_hex = '0x' and t.value > 0
                then 'EOA'
                else null
            end as category
            , CAST(current_timestamp() AS TIMESTAMP_NTZ) AS last_updated_timestamp
        from {{ source("sei_dune", "transactions") }} as t
        left join sei_account_abstraction_contracts aa on t.hash_hex = aa.tx_hash_hex
        left join new_contracts nc_direct on lower(t.to_hex) = lower(nc_direct.address)
        left join new_contracts nc_aa on lower(aa.contract_address_hex) = lower(nc_aa.address) 
            and nc_direct.address is null  -- only use AA contract if direct match doesn't exist
        left join prices on raw_date::date = prices.date
        {% if is_incremental() %}
        where
            -- this filter will only be applied on an incremental run
            block_time
            >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

            or
            coalesce(nc_direct.last_updated, nc_aa.last_updated)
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
        max(account_abstraction_sca) as account_abstraction_sca,
        max(last_updated_timestamp) as last_updated_timestamp,
        max(contract_last_updated_timestamp) AS contract_last_updated_timestamp
    from sei_transactions
    group by tx_hash
