{#
    RAW (view): projection of SDF's pre-computed daily account balances.
    Source: crypto-stellar.crypto_stellar_dbt.account_balances__daily_agg
    Source partition: day DATE DAY.
    SDF splits balance into 4 components (trustline + offer + liquidity_pool
    + contract); Bronze sums and preserves component breakdown.

    Per-(day, account, asset) grain — already at the analytic grain we want.
#}

{{ config(materialized='view') }}

select
    day as closed_at_date,
    account_id,
    asset_type,
    asset_code,
    asset_issuer,
    contract_id,
    liquidity_pool_balance,
    offer_balance,
    trustline_balance,
    contract_balance
from {{ source("CRYPTO_STELLAR_DBT", "account_balances__daily_agg") }}
