{{ config(
    materialized='table',
    database='GOLD',
    schema='SVM_METADATA',
    tags=['svm', 'dimensions']
) }}

select
    mint_address,
    symbol,
    decimals,
    coingecko_id,
    true as is_current,
    current_timestamp::timestamp_ntz as effective_start_ts,
    null::timestamp_ntz as effective_end_ts
from {{ ref('svm_stablecoin_contracts_seed') }}
