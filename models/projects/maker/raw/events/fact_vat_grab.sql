{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_vat_grab"
    )
}}

with logs as (
    SELECT
        *
    FROM
        {{ ref('fact_ethereum_events') }}
    WHERE
        topics [0] in (
            '0x85258d09e1e4ef299ff3fc11e74af99563f022d21f3f940db982229dc2a3358c',
            '0xa716da86bc1fb6d43d1493373f34d7a418b619681cd7b90f7ea667ba1489be28',
            '0x7bab3f4000000000000000000000000000000000000000000000000000000000',
            '0x7cdd3fde00000000000000000000000000000000000000000000000000000000'
        )
),
bark as(
    SELECT
        block_timestamp,
        transaction_hash,
        CASE
            WHEN topics [1] LIKE '%4449524543542%' THEN -- Direct modules
            pc_dbt_db.prod.HEX_TO_INT(SUBSTR(data, 67, 64))
            ELSE pc_dbt_db.prod.HEX_TO_INT(SUBSTR(data, 67, 64))::numeric * -1
        END AS dart,
        pc_dbt_db.prod.HEX_TO_UTF8(RTRIM(topics [1], 0)) as ilk
    FROM
        logs
    WHERE
        topics [0] = '0x85258d09e1e4ef299ff3fc11e74af99563f022d21f3f940db982229dc2a3358c'
),
grab as(
    SELECT
        block_timestamp,
        transaction_hash,
        pc_dbt_db.prod.HEX_TO_UTF8(rtrim(topics [1], 0)) as ilk,
        PC_DBT_DB.PROD.HEX_TO_SIGNED_INT(SUBSTR(data, 459, 64))::number as dart
    FROM
        logs
    WHERE
        topics [0] = '0x7bab3f4000000000000000000000000000000000000000000000000000000000'
),
bite as (
    SELECT
        block_timestamp,
        transaction_hash,
        CASE
            WHEN topics [1] LIKE '%4449524543542%' THEN -- Direct modules
            pc_dbt_db.prod.HEX_TO_INT(SUBSTR(data, 67, 64))
            ELSE pc_dbt_db.prod.HEX_TO_INT(SUBSTR(data, 67, 64))::numeric * -1
        END AS dart,
        pc_dbt_db.prod.HEX_TO_UTF8(RTRIM(topics [1], 0)) as ilk
    FROM
        logs
    WHERE
        topics [0] = '0xa716da86bc1fb6d43d1493373f34d7a418b619681cd7b90f7ea667ba1489be28'
),
slip_raw as (
    SELECT
        block_timestamp,
        transaction_hash,
        CASE
            WHEN topics [1] LIKE '%4449524543542%'
            AND length(pc_dbt_db.prod.HEX_TO_INT(topics [3])) < 50 THEN -- Direct modules
            pc_dbt_db.prod.HEX_TO_INT(topics [3])
            WHEN length(pc_dbt_db.prod.HEX_TO_INT(topics [3])) < 50 THEN pc_dbt_db.prod.HEX_TO_INT(topics [3])::numeric * -1
        END AS dart,
        pc_dbt_db.prod.HEX_TO_UTF8(RTRIM(topics [1], 0)) as ilk
    FROM
        logs
    WHERE
        topics [0] = '0x7cdd3fde00000000000000000000000000000000000000000000000000000000'
),
slip as(
    SELECT
        block_timestamp,
        transaction_hash,
        min(dart) as dart,
        -- collision on certain tx where there are two calls to slip()
        ilk
    FROM
        slip_raw
    GROUP BY
        1,
        2,
        4
),
agg as(
    SELECT
        distinct g.block_timestamp,
        g.transaction_hash,
        coalesce(b.dart, t.dart, g.dart, s.dart) as dart,
        g.ilk as ilk
    FROM
        grab g
        LEFT JOIN bark b using(transaction_hash, ilk)
        LEFT JOIN bite t using(transaction_hash, ilk)
        LEFT JOIN slip s using(transaction_hash, ilk)
)
select
    *
from
    agg
where
    dart is not null
