{{
    config(
        materialized='incremental',
        unique_key=['server_address', 'payer_address', 'funding_date'],
        incremental_strategy='merge',
        snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
        post_hook="DELETE FROM {{ this }} WHERE funding_date < DATEADD('day', -14, CURRENT_DATE())"
    )
}}

{# Detect server-funded-payer relationships for fraud detection #}
{# Depth-1: Server transferred TIP-20 directly to payer within 7 days #}
{# Depth-2: Server → Intermediary → Payer within 7 days #}
{# Derives MPP addresses from bronze to avoid circular dependency with fact_mpp_txns #}
{# Address normalization: all addresses guaranteed lowercase by TEMPO_BRONZE bronze layer #}

{% set transfer_with_memo_topic = '0x57bc7354aa85aed339e000bccffabbc529466af35f0772c8f8ee1145927de7f0' %}

{# Note: full-refresh of fact_mpp_txns beyond 14 days requires full-refresh of this model too, #}
{# otherwise historical fraud_flags will be wrong (funded pairs older than 14 days are pruned). #}

with mpp_events as (
    select distinct transaction_hash, block_date
    from {{ source('TEMPO_BRONZE', 'FACT_EVENTS') }}
    where topic_0 = '{{ transfer_with_memo_topic }}'
        and contract_address like '0x20c0%'
        {% if is_incremental() %}
            and block_date >= dateadd('day', -14, current_date())
        {% endif %}
),

mpp_txn_addresses as (
    select distinct
        t.from_address as payer,
        coalesce(t.to_address, tip20.recipient) as server,
        t.block_date
    from {{ source('TEMPO_BRONZE', 'FACT_TRANSACTIONS') }} t
    inner join mpp_events m on t.transaction_hash = m.transaction_hash and t.block_date = m.block_date
    left join {{ source('TEMPO_BRONZE', 'FACT_TIP20_TRANSFERS') }} tip20
        on t.transaction_hash = tip20.transaction_hash
        and tip20.recipient != '0xfeec000000000000000000000000000000000000'
    where t.tx_succeeded = true
        {% if is_incremental() %}
            and t.block_date >= dateadd('day', -14, current_date())
        {% endif %}
),

servers as (
    select distinct server as address from mpp_txn_addresses where server is not null
),

payers as (
    select distinct payer as address from mpp_txn_addresses
),

-- 14-day rolling window applied unconditionally (both full-refresh and incremental).
-- This is intentional: funded-pair detection only needs recent transfers.
-- Historical fraud_flags are preserved in fact_mpp_txns; if that model is full-refreshed
-- beyond 14 days, this model must also be full-refreshed first.
relevant_transfers as (
    select
        sender as from_address,
        recipient as to_address,
        block_date as transfer_date,
        block_timestamp as transfer_timestamp
    from {{ source('TEMPO_BRONZE', 'FACT_TIP20_TRANSFERS') }}
    where block_date >= dateadd('day', -14, current_date())
        and recipient != '0xfeec000000000000000000000000000000000000'
        and sender != '0x0000000000000000000000000000000000000000'
        and recipient != '0x0000000000000000000000000000000000000000'
        and (
            sender in (select address from servers union select address from payers)
            or recipient in (select address from servers union select address from payers)
        )
),

transfer_agg as (
    select
        from_address, to_address, transfer_date,
        min(transfer_timestamp) as min_ts,
        max(transfer_timestamp) as max_ts
    from relevant_transfers
    group by 1, 2, 3
),

server_outflows as (
    select * from transfer_agg where from_address in (select address from servers)
),

payer_inflows as (
    select * from transfer_agg where to_address in (select address from payers)
),

charge_pairs as (
    select distinct
        block_date as date, payer as payer_address, server as server_address
    from mpp_txn_addresses
    where server is not null
),

depth1 as (
    select p.server_address, p.payer_address, p.date as funding_date, 1 as funding_depth
    from charge_pairs p
    where exists (
        select 1 from server_outflows so
        where so.from_address = p.server_address
            and so.to_address = p.payer_address
            and so.max_ts >= dateadd('day', -7, p.date)
            and so.min_ts < p.date
    )
),

depth2 as (
    select p.server_address, p.payer_address, p.date as funding_date, 2 as funding_depth
    from charge_pairs p
    where exists (
        select 1
        from server_outflows so
        inner join payer_inflows pi on so.to_address = pi.from_address and so.min_ts < pi.max_ts
        where so.from_address = p.server_address
            and pi.to_address = p.payer_address
            and so.max_ts >= dateadd('day', -7, p.date)
            and so.min_ts < p.date
    )
    and not exists (
        select 1 from depth1 d1
        where d1.server_address = p.server_address
            and d1.payer_address = p.payer_address
            and d1.funding_date = p.date
    )
)

select server_address, payer_address, funding_date, funding_depth from depth1
union all
select server_address, payer_address, funding_date, funding_depth from depth2
