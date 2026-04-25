{{
    config(
        materialized="incremental",
        snowflake_warehouse="LAYERZERO",
        unique_key="date",
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
    )
}}

with raw_inflows as (
    select
        date(block_timestamp) as date,
        sum(amount) as buybacks_native
    from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
    where lower(contract_address) = lower('0x6985884c4392d348587b19cb9eaaf157f13271cd')
      and lower(to_address) = lower('0x6ac55e733dff03a54251670df0667774e8f7d28f')
      and date(block_timestamp) >= '2025-09-01'
    {% if is_incremental() %}
      and date(block_timestamp) >= dateadd(day, -3, (select max(date) from {{ this }}))
    {% endif %}
    group by 1
)
, prices as (
    {{ get_coingecko_metrics('layerzero') }}
)

select
    r.date
    , coalesce(r.buybacks_native, 0) as buybacks_native
    , coalesce(r.buybacks_native, 0) * p.price as buybacks
from raw_inflows r
left join prices p using (date)
order by 1
