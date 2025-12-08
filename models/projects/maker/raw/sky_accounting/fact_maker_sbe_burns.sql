{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_sbe_burns"
    )
}}

with sbe_burns_preunioned as (
    select
        block_timestamp as ts,
        transaction_hash as hash,
        sum(rad) as value
    from {{ ref('fact_vat_move') }}
    where src_address = lower('0xa950524441892a31ebddf91d3ceefa04bf454466') -- Vow
    and dst_address in (
        lower('0x0c10ae443ccb4604435ba63da80ccc63311615bc') -- FlapperUniV2: Ended 2024 Sept
    )
    group by 1, 2
)
select
    ts,
    hash,
    31420 as code,  -- MKR Burns
    -value as value       -- decreased equity
from sbe_burns_preunioned
union all
select
    ts,
    hash,
    21120 as code, -- dai
    value as value       -- increased liability
from sbe_burns_preunioned
