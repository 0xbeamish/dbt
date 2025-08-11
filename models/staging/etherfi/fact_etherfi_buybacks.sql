{{
    config(
        materialized="incremental",
        snowflake_warehouse="ETHERFI",
        unique_key=["transaction_hash", "transaction_index", "event_index"],
    )
}}


SELECT 
    'cowswap' as project
    , block_timestamp
    , transaction_hash
    , transaction_index
    , event_index
    , from_address
    , to_address
    , contract_address
    , amount as buybacks
    , amount_native as buybacks_native
FROM {{ ref('fact_ethereum_token_transfers') }}
WHERE from_address = lower('0x9008D19f58AAbD9eD0D60971565AA8510560ab41')
AND to_address = lower('0x2f5301a3D59388c509C65f8698f521377D41Fd0F') -- EtherFi DAO address
AND contract_address = lower('0xfe0c30065b384f05761f15d0cc899d4f9f9cc0eb') -- ETHFI token address
{% if is_incremental() %}
    AND block_timestamp >= (select max(block_timestamp) from {{ this }})
{% endif %}

{% if not is_incremental() %}
-- Hardcode past offchain buybacks
UNION ALL

select 
    project
    , block_timestamp
    , NULL as transaction_hash
    , NULL as transaction_index
    , NULL as event_index
    , NULL as from_address
    , NULL as to_address
    , NULL as contract_address
    , amount_usd as buybacks
    , token_bought_amount as buybacks_native
from (
    values 
        ('offchain', cast('2024-07-31' as timestamp), 64824.120603, 129000),
        ('offchain', cast('2024-08-31' as timestamp), 83333.3333333, 110000),
        ('offchain', cast('2024-09-30' as timestamp), 48295.4545455, 85000),
        ('offchain', cast('2024-10-31' as timestamp), 81944.4444444, 118000),
        ('offchain', cast('2024-11-30' as timestamp), 68093.385214, 175000),
        ('offchain', cast('2024-12-31' as timestamp), 82949.3087558, 180000),
        ('offchain', cast('2025-01-31' as timestamp), 100000, 165000),
        ('offchain', cast('2025-02-28' as timestamp), 126429.975704, 120000),
        ('offchain', cast('2025-03-31' as timestamp), 181716.860902, 105000),
        ('offchain', cast('2025-04-30' as timestamp), 203245.147522, 120000)
) as tmp_table (project, block_timestamp, token_bought_amount, amount_usd)

{% endif %}