{{
    config(
        materialized='incremental',
        unique_key='transaction_hash',
        incremental_strategy='merge',
        snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
        cluster_by=['block_date'],
    )
}}

{# MPP charge transactions on Tempo chain #}
{# Identified by TransferWithMemo events on TIP-20 contracts (0x20c0 prefix) #}
{# fraud_flag = 1 if payer == recipient (circular) or server funded payer within 7 days #}
{# Address normalization: all addresses are guaranteed lowercase by TEMPO_BRONZE bronze layer #}

{% set transfer_with_memo_topic = '0x57bc7354aa85aed339e000bccffabbc529466af35f0772c8f8ee1145927de7f0' %}
{% set lookback_days = 3 %}


with mpp_events as (
    select distinct
        transaction_hash,
        block_date
    from {{ source('TEMPO_BRONZE', 'FACT_EVENTS') }}
    where topic_0 = '{{ transfer_with_memo_topic }}'
        -- 0x20c0 prefix = TIP-20 token contracts (Tempo's deterministic precompile address scheme)
        and contract_address like '0x20c0%'
        {% if is_incremental() %}
            and block_date >= dateadd('day', -{{ lookback_days }}, current_date())
        {% endif %}
),

mpp_txns as (
    select
        t.block_number,
        t.block_timestamp,
        t.block_date,
        t.transaction_hash,
        t.from_address,
        t.to_address,
        t.tx_fee,
        t.gas_used,
        t.artemis_chain_id,
        t.chain
    from {{ source('TEMPO_BRONZE', 'FACT_TRANSACTIONS') }} t
    inner join mpp_events m
        on t.transaction_hash = m.transaction_hash
        and t.block_date = m.block_date
    where t.tx_succeeded = true
        {% if is_incremental() %}
            and t.block_date >= dateadd('day', -{{ lookback_days }}, current_date())
        {% endif %}
),

tip20_payments as (
    select
        transaction_hash,
        -- MPP charges typically have one non-fee TIP-20 transfer per tx.
        -- max() is deterministic in practice; if multiple, picks lexicographically highest.
        max(contract_address) as token_address,
        max(recipient) as transfer_recipient,
        sum(
            additional_chain_metadata:decoded_event_data:decoded_log:value::float
        ) as tip20_amount_raw
    from {{ source('TEMPO_BRONZE', 'FACT_TIP20_TRANSFERS') }}
    where recipient != '0xfeec000000000000000000000000000000000000'
        {% if is_incremental() %}
            and block_date >= dateadd('day', -{{ lookback_days }}, current_date())
        {% endif %}
    group by transaction_hash
),

funded_pairs as (
    select distinct server_address, payer_address, funding_date
    from {{ ref('fact_mpp_funded_pairs') }}
),

base_txns as (
    select
        t.block_number,
        t.block_timestamp,
        t.block_date,
        t.transaction_hash,
        t.from_address as payer,
        coalesce(t.to_address, tip20.transfer_recipient) as recipient,
        tip20.token_address,
        tip20.tip20_amount_raw,
        -- TIP-20 tokens use 6 decimal places (enshrined stablecoin standard on Tempo)
        (tip20.tip20_amount_raw / 1e6)::float as amount_usd,
        t.gas_used,
        t.tx_fee,
        t.chain,
        t.artemis_chain_id
    from mpp_txns t
    left join tip20_payments tip20 on t.transaction_hash = tip20.transaction_hash
)

select
    bt.block_number,
    bt.block_timestamp,
    bt.block_date,
    bt.transaction_hash,
    bt.payer,
    bt.recipient,
    bt.token_address,
    bt.tip20_amount_raw,
    bt.amount_usd,
    bt.gas_used,
    bt.tx_fee,
    bt.chain,
    bt.artemis_chain_id,
    case
        when bt.payer = bt.recipient then 1
        when fp.payer_address is not null then 1
        else 0
    end as fraud_flag,
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at
from base_txns bt
left join funded_pairs fp
    on bt.recipient = fp.server_address
    and bt.payer = fp.payer_address
    and bt.block_date = fp.funding_date
