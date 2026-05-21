{{
    config(
        materialized="incremental",
        snowflake_warehouse="SNOWPARK_WAREHOUSE",
        alias="fact_pumpfun_direct_decoded_fees",
        incremental_strategy="merge",
        unique_key=['date'],
        on_schema_change="append_new_columns",
        merge_exclude_columns=["created_on"],
        full_refresh=var("full_refresh", false),
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with pump_idl as (
    select parse_json(
        replace(parquet_raw::string, '"fields":["bool"]', '"fields":[{"name":"value","type":"bool"}]')
    ) as idl
    from {{ source('SNOWPIPE_DB', 'FACT_ARTEMIS_ABIS') }}
    where contract_address = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P_v3'
    limit 1
)

, long_inner_events as (
    select
        block_timestamp,
        instruction:data::string as encoded_data
    from {{ source('SOLANA_FLIPSIDE', 'fact_events_inner') }}
    where program_id = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P'
    and length(instruction:data::string) > 100
    and block_timestamp::date >= '2026-02-11'
    {% if is_incremental() and backfill_date is none %}
    and block_timestamp::date > (select dateadd(day, -3, max(date)) from {{ this }})
    {% endif %}
    {% if backfill_date is not none %}
    and block_timestamp::date >= '{{ backfill_date }}'
    {% endif %}
)

, decoded as (
    select
        long_inner_events.block_timestamp::date as date,
        parse_json(
            decode_solana_inner_instruction_batch_v2(pump_idl.idl::string, long_inner_events.encoded_data)
        ) as decoded_data,
        p.price as sol_price
    from long_inner_events
    cross join pump_idl
    left join {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }} p
        on p.hour = date_trunc('hour', long_inner_events.block_timestamp)
        and p.token_address = 'So11111111111111111111111111111111111111112'
)

select
    date,
    count(*) as trade_count,
    sum(decoded_data:fee::number / 1e9) as fee_native,
    sum(decoded_data:fee::number / 1e9 * sol_price) as fee_usd,
    sum(decoded_data:creator_fee::number / 1e9) as creator_fee_native,
    sum(decoded_data:creator_fee::number / 1e9 * sol_price) as creator_fee_usd,
    sum(
        case
            when decoded_data:creator_fee::number = 0 and decoded_data:fee_basis_points::number > 0
            then decoded_data:sol_amount::number * 30 / 10000 / 1e9
            else 0
        end
    ) as cashback_fee_native,
    sum(
        case
            when decoded_data:creator_fee::number = 0 and decoded_data:fee_basis_points::number > 0
            then decoded_data:sol_amount::number * 30 / 10000 / 1e9 * sol_price
            else 0
        end
    ) as cashback_fee_usd
from decoded
where decoded_data is not null
and decoded_data:fee is not null
group by date
