{{config(
    materialized="table",
    snowflake_warehouse="SQUADS"
)}}

SELECT base.*, f.value as matching_account
FROM {{ref("fact_squads_drift_DepositRecord")}} base,
     LATERAL FLATTEN(input => base.account_keys) f
WHERE base.succeeded = TRUE
    -- and f.value:pubkey::STRING in ('EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v')
    and f.value:pubkey::STRING in ('EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v', 'GXWqPpjQpdz7KZw9p7f5PX2eGxHAhvpNXiviFkAB8zXg')
qualify row_number() over (partition by transaction_hash order by block_timestamp desc) = 1