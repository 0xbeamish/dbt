{{
    config(
        materialized="incremental",
        unique_key="tx_hash",
        snowflake_warehouse="ANALYTICS_XL",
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
        where chain = 'monad'
    ),
    transactions AS (
        select
            hash_hex AS tx_hash, 
            coalesce(to_hex, from_hex) as contract_address, 
            block_time AS block_timestamp, 
            block_date AS raw_date,
            from_hex AS from_address,
            to_hex AS to_address,
            gas_price * gas_used / 1e18 AS gas, 
            NULL AS gas_usd,
            gas_price AS receipt_effective_gas_price,
            gas_used AS receipt_gas_used,
            l1_fee AS receipt_l1_fee,
            l1_fee_scalar AS receipt_l1_fee_scalar
        from {{ source("MONAD_DUNE", "transactions") }} as t
        qualify row_number() over (partition by hash_hex order by block_time desc) = 1
    )
select
    t.tx_hash,
    t.contract_address,
    t.block_timestamp,
    t.raw_date,
    t.from_address,
    t.to_address,
    t.gas,
    t.gas_usd,
    -- (t.gas * p.price) gas_usd,
    'monad' as chain,
    new_contracts.name,
    new_contracts.app,
    new_contracts.friendly_name,
    new_contracts.sub_category,
    case
        when new_contracts.category is not null
        then new_contracts.category
        else null
    end as category,
    t.receipt_effective_gas_price,
    t.receipt_gas_used,
    t.receipt_l1_fee,
    t.receipt_l1_fee_scalar,
    new_contracts.last_updated AS contract_last_updated_timestamp
from transactions t
left join new_contracts on lower(t.to_address) = lower(new_contracts.address)
-- left join prices on raw_date = prices.date
