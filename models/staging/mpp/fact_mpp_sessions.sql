{{
    config(
        materialized='incremental',
        unique_key=['transaction_hash', 'event_index'],
        incremental_strategy='merge',
        snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
        cluster_by=['block_date'],
    )
}}

{# MPP session events from the TempoStreamChannel escrow contract #}
{# Contract: 0x33b901018174DDabE4841042ab76ba85D4e24f25 (mainnet, chain 4217) #}
{# Address normalization: contract_address guaranteed lowercase by TEMPO_BRONZE bronze layer; #}
{# payer/payee extracted from topics via right(, 40) which preserves bronze lowercase #}

{% set escrow_contract = '0x33b901018174ddabe4841042ab76ba85d4e24f25' %}
{% set topic_channel_opened = '0xcd6e60364f8ee4c2b0d62afc07a1fb04fd267ce94693f93f8f85daaa099b5c94' %}
{% set topic_settled = '0x92ed5fe0fe56b3f4185e688efb342e92a4492b9df29ad5de596c44e64d097b51' %}
{% set topic_channel_closed = '0xf5a36fc00a96cbb9cf1f8f59299165e1d8ffffe94396d82904b4da524d16bbce' %}
{% set topic_close_requested = '0x954713a76f662e722c13c5c6b321bbf47433dd95a8c689ed3e6ffcfa1ace25f4' %}
{% set lookback_days = 3 %}


with escrow_events as (
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.event_index,
        e.topic_0,
        e.topic_1 as channel_id,
        e.topic_2 as payer_raw,
        e.topic_3 as payee_raw,
        e.data,
        case
            when e.topic_0 = '{{ topic_channel_opened }}' then 'channel_opened'
            when e.topic_0 = '{{ topic_settled }}' then 'settled'
            when e.topic_0 = '{{ topic_channel_closed }}' then 'channel_closed'
            when e.topic_0 = '{{ topic_close_requested }}' then 'close_requested'
        end as event_type
    from {{ source('TEMPO_BRONZE', 'FACT_EVENTS') }} e
    where e.contract_address = '{{ escrow_contract }}'
        and e.topic_0 in (
            '{{ topic_channel_opened }}',
            '{{ topic_settled }}',
            '{{ topic_channel_closed }}',
            '{{ topic_close_requested }}'
        )
        {% if is_incremental() %}
            and e.block_date >= dateadd('day', -{{ lookback_days }}, current_date())
        {% endif %}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    event_index,
    event_type,
    channel_id,
    '0x' || right(payer_raw, 40) as payer,
    '0x' || right(payee_raw, 40) as payee,
    -- Settled event ABI: data = cumulativeAmount(uint256, 32 bytes) | deltaPaid(uint256, 32 bytes)
    -- deltaPaid is word 2 at hex offset 67-130. TIP-20 uses 6 decimal places.
    -- We decode last 16 hex chars (8 bytes) which is sufficient for TIP-20 amounts.
    case
        when event_type = 'settled' and length(data) >= 130
        then to_number(right(substr(data, 67, 64), 16), repeat('X', 16))::float / 1e6
    end as settled_amount_usd,
    -- ChannelOpened event ABI: data = token(address) | authorizedSigner(address) | salt(bytes32) | deposit(uint256)
    -- deposit is word 4 at hex offset 195-258. TIP-20 uses 6 decimal places.
    case
        when event_type = 'channel_opened' and length(data) >= 258
        then to_number(right(substr(data, 195, 64), 16), repeat('X', 16))::float / 1e6
    end as deposit_amount_usd,
    'tempo' as chain,
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at
from escrow_events
