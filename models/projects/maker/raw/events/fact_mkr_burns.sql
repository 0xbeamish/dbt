{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_mkr_burns"
    )
}}

WITH mkr_burns_preunioned AS (
    SELECT
        block_timestamp AS ts,
        transaction_hash AS hash,
        SUM(CAST(rad AS DOUBLE)) AS value
    FROM {{ ref('fact_vat_move') }}
    WHERE src_address = '0xa950524441892a31ebddf91d3ceefa04bf454466' -- vow
    and dst_address in (
            '0xdfe0fb1be2a52cdbf8fb962d5701d7fd0902db9f' -- Flapper: Ended 2020 Feb
            , '0xc4269cc7acdedc3794b221aa4d9205f564e27f0d' -- Flapper: Ended 2022 Jan
        )
    GROUP BY block_timestamp, transaction_hash
)

SELECT
    ts,
    hash,
    31420 AS code,
    -value AS value --decreased equity
FROM mkr_burns_preunioned

UNION ALL

SELECT
    ts,
    hash,
    21120 AS code,
    value --increased liability
FROM mkr_burns_preunioned