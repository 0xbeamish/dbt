{{
    config(
        materialized="table",
        snowflake_warehouse="RAYDIUM"
    )
}}

-- Labels Raydium AMM v2/v3 program addresses (smart contract programs)
-- These are protocol-level programs that manage liquidity pools
-- Distinct from pool/vault addresses labeled in other models

with raydium_programs as (
    -- AMM v2 Programs (16 total)
    select
        '8tA74jqYPNmr8pcvZE3FBxmLMDqFMvZryny8XojCD5CE' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select '7t51g6PFAfnBtWqooQhHErneVqQb4SN1QuPnG7iGa87M' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select '5fHS778vozoDDYzzJz2xYG39whTzGGW6bF71GVxRyMXi' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'CzVe191iLM2E31DBW7isXpZBPtcufRRsaxNRc8uShcEs' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'G2zmxUhRGn12fuePJy9QsmJKem6XCRnmAEkf8G6xcRTj' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'H617sH2JNjMqPhRxsu43C8vDYfjZrFuoMEKdJyMu7V3t' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'CJukFFmH9FZ98uzFkUNgqRn8xUmSBTUETEDUMxZXk6p8' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'DoZyq9uo3W4WWBZJvPCvfB5cCBFvjU9oq3DdYjNgJNRX' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'Gej1jXVRMdDKWSxmEZ78KJp5jruGJfR9dV3beedXe3BG' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'FUDEbQKfMTfAaKS3dGdPEacfcC9bRpa5gmmDW8KNoUKp' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select '3NAqRJFepsd2dae98Yj7uALQxiV1YRcZJoUcuXErK1FF' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select '9RPGJb7pSyiLKKACmeoSgqeypiEymZneBHWbHerQC9Qm' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select '7r5YjMLMnmoYkD1bkyYq374yiTBG9XwBHMwi5ZVDptre' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select '6vMeQvJcC3VEGvtZ2TDXcShZerevxkqfW43yjX14vmSz' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'CvcqJtGdS9C1jKKFzgCi5p8qsnR5BZCohWvYMBJXcnJ8' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'AiYm8jzb2WB4HTTFTHX1XCS7uVSQM5XwWnMsure5sMeQY' as address,
        'Raydium AMM v2 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    -- AMM v3 Programs (10 total)
    union all

    select 'DujWhSxnwqFd3TrLfScyUhJ3FdoaHrmoiVE6kU4ETQyL' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'D6F5CDaLDCHHWfE8kMLbMNAFULXLfM572AGDx2a6KeXc' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'Eg6sR9H28cFaek5DVdgxxDcRKKbS85XvCFEzzkdmYNhq' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select '8g2nHtayS2JnRxaAY5ugsYC8CwiZutQrNWA9j2oH8UVM' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'DTQTBTSy3tiy7kZZWgaczWxs9snnTVTi8DBYBzjaVwbj' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'Bk2G4zhjB7VmRsaBwh2ijPwq6tavMHALEq4guogxsosT' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'ENjXaFNDiLTh44Gs89ZtfUH2i5MGLLkfYbSY7TmP4Du3' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select '9uzWJD2WqJYSmB6UHSyPMskFGoP5L6hB7FxqUdYP4Esm' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'Fy6SnHwAkxoGMhUH2cLu2biqAnHmaAwFDDww9k6gq5ws' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type

    union all

    select 'GoRindEPofTJ3axsonTnbyf7cFwdFdG1A3MG9ENyBZsn' as address,
        'Raydium AMM v3 Program' as name,
        'raydium' as artemis_application_id,
        'solana' as chain,
        false as is_token,
        null as is_fungible,
        'spot_pool' as type
)

select
    address,
    name,
    artemis_application_id,
    chain,
    is_token,
    is_fungible,
    type,
    current_timestamp() as last_updated
from raydium_programs
where address is not null
  and address != ''
