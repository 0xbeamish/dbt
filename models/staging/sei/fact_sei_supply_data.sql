{{
    config(
        materialized="table",
        snowflake_warehouse="SEI",
    )
}}

WITH raw_data AS (
    SELECT
        date
        , private_cumulative_supply -- manually modeled out
        , 300000000 as binance_cumulative_supply
        , team_cumulative_supply -- manually modeled out
        , 900000000 as foundation_cumulative_supply -- since we don't have the foundation wallets, we assume they're removed from circulation from the start (https://blog.sei.io/seis-future-proofed-tokenomics-setting-the-scene-sei-is-an-open-source-permissionless-layer-1-blockchain-specifically-designed-in-response-to-the-fundamental-use-case-of-blockchains-the/)
        , 4800000000  as eco_system_cumulative_supply -- (https://blog.sei.io/seis-future-proofed-tokenomics-setting-the-scene-sei-is-an-open-source-permissionless-layer-1-blockchain-specifically-designed-in-response-to-the-fundamental-use-case-of-blockchains-the/)
        , 10000000000 as total_supply_native -- (https://blog.sei.io/seis-future-proofed-tokenomics-setting-the-scene-sei-is-an-open-source-permissionless-layer-1-blockchain-specifically-designed-in-response-to-the-fundamental-use-case-of-blockchains-the/)
    FROM {{ source('MANUAL_STATIC_TABLES', 'sei_daily_supply_data') }}
)
, forward_filled AS (
    SELECT
        date
        , 2000000000 - COALESCE( -- raw data is cumulative tokens vested; default to 0 before first vesting event
            NULLIF(private_cumulative_supply, 0),
            LAST_VALUE(NULLIF(private_cumulative_supply, 0)) IGNORE NULLS OVER (
                ORDER BY date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ),
            0
        ) AS private_cumulative_supply
        , binance_cumulative_supply
        , 2000000000 - COALESCE( -- raw data is cumulative tokens vested; default to 0 before first vesting event
            NULLIF(team_cumulative_supply, 0),
            LAST_VALUE(NULLIF(team_cumulative_supply, 0)) IGNORE NULLS OVER (
                ORDER BY date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ),
            0
        ) AS team_cumulative_supply
        , foundation_cumulative_supply
        , eco_system_cumulative_supply
        , total_supply_native
    FROM raw_data
)
SELECT * FROM forward_filled
