{{
    config(
        materialized="table",
    )
}}

-- Fireblocks wallet addresses on Solana
-- Derived from transactions signed by known Fireblocks signers
-- Expected result set: ~1-5k unique wallet addresses
select distinct
    trim(account_keys[3]['pubkey'], '""') as address
from {{ source('SOLANA_FLIPSIDE', 'fact_transactions') }}
where block_timestamp >= '2024-09-01'::timestamp
    and trim(signers[0], '"') in (
        '6CbCdDd2fm72TQmD2cGHzvMiD91amWsDBcwqA5ERnJyN',
        'BzwyzZGH6eZyzmSYSXVawTyiNxfddBiRLsognh78VesP',
        'EbsUZEFAU23Z2SgAymFtU2hADLiyNLzaPLKiJfvpKnE7'
    )
