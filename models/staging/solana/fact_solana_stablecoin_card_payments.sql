{{
    config(
        materialized="incremental",
        unique_key=["date", "application"],
    )
}}

-- Exodus card payments: stablecoin transfers to Exodus card deposit address
-- Source: fact_solana_stablecoin_transfers (has pre-computed date column)
-- Start date 2024-01-01: Exodus card program availability on Solana
select
    date,
    'Exodus' as application,
    'card' as payment_type,
    sum(transfer_volume) as amount
from {{ ref('fact_solana_stablecoin_transfers') }}
where lower(to_address) = lower('BHEKb1J4oRJP3A8XTCgvB9opPDGD5L9wDQPpUf3oPK1N')
    {% if is_incremental() %}
    and date >= (select max(date) from {{ this }})
    {% else %}
    and date >= '2024-01-01'
    {% endif %}
group by 1

union all

-- Solayer card payments: stablecoin transfers to Solayer card deposit addresses
-- Start date 2024-01-01: Solayer card program availability on Solana
select
    date,
    'Solayer' as application,
    'card' as payment_type,
    sum(transfer_volume) as amount
from {{ ref('fact_solana_stablecoin_transfers') }}
where lower(to_address) in (
    lower('EZYC52PvmZrsifqU6Dpt9qZ3onYmBpUR1UmFn47i3KF7'),
    lower('5sw2YMvCaLvd6Mr6EPPUk3xQbKAoqiawqgjEf2ofm9rb')
)
    {% if is_incremental() %}
    and date >= (select max(date) from {{ this }})
    {% else %}
    and date >= '2024-01-01'
    {% endif %}
group by 1
