{{
    config(
        materialized="incremental",
        snowflake_warehouse="PENDLE",
        unique_key = "market_address"
    )
}}

SELECT
    m.market_address,
    m.pt_address,
    pt.sy_address,
    m.block_timestamp
FROM {{ ref('dim_pendle_hyperevm_markets') }} m
LEFT JOIN {{ ref('dim_pendle_pt_metadata') }} pt ON LOWER(m.pt_address) = LOWER(pt.pt_address)
WHERE pt.chain = 'hyperevm'
