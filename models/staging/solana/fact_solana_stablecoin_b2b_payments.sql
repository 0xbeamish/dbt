{{
    config(
        materialized="incremental",
        unique_key=["date", "application"],
    )
}}

-- Fireblocks B2B payments: stablecoin transfers from known Fireblocks wallets
-- 0.1 multiplier: Verified with Fireblocks partnership team (Jan 2025) that 10% of their transfer volume is payments-related
-- Start date 2024-09-01: Fireblocks Solana wallet data availability begins here
select
    date,
    'fireblocks' as application,
    'b2b' as payment_type,
    sum(transfer_volume) * 0.1 as amount
from {{ ref('fact_solana_stablecoin_transfers') }} stt
inner join {{ ref('dim_solana_fireblocks_wallets') }} fw
    on lower(stt.from_address) = lower(fw.address)
where 1=1
    {% if is_incremental() %}
    and date >= (select max(date) from {{ this }})
    {% else %}
    and date >= '2024-09-01'
    {% endif %}
group by 1, 2, 3
