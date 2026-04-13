{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_mpp_sessions",
    materialized="incremental",
    unique_key=["transaction_hash", "channel_id", "event_type"],
    incremental_strategy="merge",
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="TRANSFORM",
    schema="MPP",
    group="mpp"
) }}

{# MPP session events from the TempoStreamChannel escrow contract #}
{# Contract: 0x33b901018174DDabE4841042ab76ba85D4e24f25 (mainnet, chain 4217) #}
{# fraud_flag = 1 if payer == payee (circular) or payee funded payer (server-funded) #}
{# Fraud is determined at channel level (from ChannelOpened) and propagated to all events via channel_id #}
{# ⚠️ BACKFILL: transform_mpp_funded_pairs has a 14-day rolling window. Full-refresh this model #}
{# beyond 14 days requires full-refreshing funded_pairs first, or historical fraud_flags will be wrong. #}

{% set escrow_contract = '0x33b901018174ddabe4841042ab76ba85d4e24f25' %}
{% set topic_channel_opened = '0xcd6e60364f8ee4c2b0d62afc07a1fb04fd267ce94693f93f8f85daaa099b5c94' %}
{% set topic_settled = '0x92ed5fe0fe56b3f4185e688efb342e92a4492b9df29ad5de596c44e64d097b51' %}
{% set topic_channel_closed = '0xf5a36fc00a96cbb9cf1f8f59299165e1d8ffffe94396d82904b4da524d16bbce' %}
{% set topic_close_requested = '0x954713a76f662e722c13c5c6b321bbf47433dd95a8c689ed3e6ffcfa1ace25f4' %}


with escrow_events as (
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.event_index,
        e.topic_0,
        e.topic_1 as channel_id,
        lower('0x' || right(e.topic_2, 40)) as payer,
        lower('0x' || right(e.topic_3, 40)) as payee,
        e.data,
        case
            when e.topic_0 = '{{ topic_channel_opened }}' then 'channel_opened'
            when e.topic_0 = '{{ topic_settled }}' then 'settled'
            when e.topic_0 = '{{ topic_channel_closed }}' then 'channel_closed'
            when e.topic_0 = '{{ topic_close_requested }}' then 'close_requested'
        end as event_type
    from {{ ref('gold_tempo_events') }} e
    where e.contract_address = '{{ escrow_contract }}'
        and e.topic_0 in (
            '{{ topic_channel_opened }}',
            '{{ topic_settled }}',
            '{{ topic_channel_closed }}',
            '{{ topic_close_requested }}'
        )
        and {{ build_date_cte_filter(date_column='e.block_date', lookback_days=lookback_days) }}
    {# Goldsky can re-deliver the same logical event with different event_index (re-delivery) #}
    {# or different block_number (reorg). Dedup by (tx, channel, event_type), keep earliest. #}
    qualify row_number() over (
        partition by e.transaction_hash, e.topic_1, e.topic_0
        order by e.event_index
    ) = 1
)

-- WARNING: Scans ALL history (no date filter) — required for correctness.
-- Extracts token_address and fraud_flag from ChannelOpened events, propagated to all events via channel_id.
-- Queries gold_tempo_events directly (not the lookback-filtered escrow_events CTE) because
-- channel_id → token/fraud is immutable. Without this, long-running channels whose ChannelOpened
-- event is older than lookback_days would get NULL token_address or wrong fraud_flag.
--
-- ChannelOpened data layout: token(word 1) | authorizedSigner(word 2) | salt(word 3) | deposit(word 4)
-- Fraud detection (channel-level, determined once at open time):
--   circular: payer == payee (self-payment channel)
--   server-funded: payee (server) funded payer within 7 days before channel open
{# Use EXISTS instead of LEFT JOIN for funded_pairs to avoid fan-out when multiple #}
{# funding records match the same (server, payer) pair within the 7-day window. #}
, channel_metadata as (
    select
        e.topic_1 as channel_id,
        lower('0x' || right(substr(e.data, 3, 64), 40)) as token_address,
        case
            when lower('0x' || right(e.topic_2, 40)) = lower('0x' || right(e.topic_3, 40)) then 1
            when exists (
                select 1 from {{ ref('transform_mpp_funded_pairs') }} fp
                where lower('0x' || right(e.topic_3, 40)) = fp.server_address
                    and lower('0x' || right(e.topic_2, 40)) = fp.payer_address
                    and fp.funding_date between dateadd('day', -7, e.block_date) and e.block_date
            ) then 1
            else 0
        end as fraud_flag
    from {{ ref('gold_tempo_events') }} e
    where e.contract_address = '{{ escrow_contract }}'
        and e.topic_0 = '{{ topic_channel_opened }}'
    qualify row_number() over (partition by e.topic_1 order by e.block_number, e.event_index) = 1
)

select
    e.block_number,
    e.block_timestamp,
    e.block_date,
    e.transaction_hash,
    e.event_index,
    e.event_type,
    e.channel_id,
    e.payer,
    e.payee,
    cm.token_address,
    -- Settled event ABI: data = cumulativeAmount(uint256, word 1) | deltaPaid(uint256, word 2)
    -- deltaPaid is word 2 at hex offset 67-130 (0x prefix=2 chars + 64 chars for word 1 + 1 = 67).
    -- We decode last 16 hex chars (8 bytes) which is sufficient for TIP-20 amounts (6 decimals).
    case
        when e.event_type = 'settled' and length(e.data) >= 130
        then to_number(right(substr(e.data, 67, 64), 16), repeat('X', 16))::float / 1e6
    end as settled_amount_usd,
    -- ChannelOpened event ABI: data = token(address, word 1) | authorizedSigner(address, word 2)
    --                                | salt(bytes32, word 3) | deposit(uint256, word 4)
    -- deposit is word 4 at hex offset 195-258 (0x prefix=2 + 3*64 + 1 = 195).
    case
        when e.event_type = 'channel_opened' and length(e.data) >= 258
        then to_number(right(substr(e.data, 195, 64), 16), repeat('X', 16))::float / 1e6
    end as deposit_amount_usd,
    coalesce(cm.fraud_flag, 0) as fraud_flag,
    'tempo' as chain,
    'goldsky' as source_system,
    current_timestamp::timestamp_ntz as ingested_at
from escrow_events e
left join channel_metadata cm on e.channel_id = cm.channel_id
