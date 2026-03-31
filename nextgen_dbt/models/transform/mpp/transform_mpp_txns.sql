{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_mpp_txns",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="TRANSFORM",
    schema="MPP",
    group="mpp"
) }}

{# MPP charge transactions on Tempo chain #}
{# Identified by TransferWithMemo events on TIP-20 contracts (0x20c0 prefix) #}
{# Reads from gold-layer Tempo tables (not bronze) per nextgen conventions #}
{# fraud_flag = 1 if payer == recipient (circular) or server funded payer within 7 days #}

{% set transfer_with_memo_topic = '0x57bc7354aa85aed339e000bccffabbc529466af35f0772c8f8ee1145927de7f0' %}


with mpp_events as (
    select distinct
        transaction_hash,
        block_date
    from {{ ref('gold_tempo_events') }}
    where topic_0 = '{{ transfer_with_memo_topic }}'
        and contract_address like '0x20c0%'
        and (left(topic_3, 10) = '0xef1ed712' or left(topic_3, 8) = '0x6d7070')
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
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
    from {{ ref('gold_tempo_transactions') }} t
    inner join mpp_events m
        on t.transaction_hash = m.transaction_hash
        and t.block_date = m.block_date
    where t.tx_succeeded = true
        and {{ build_date_cte_filter(date_column='t.block_date', lookback_days=lookback_days) }}
),

-- TIP-20 payment details from gold events (tip20_transfer events enriched in silver layer)
tip20_payments as (
    select
        transaction_hash,
        max(contract_address) as token_address,
        -- Primary recipient = highest individual transfer amount (gets remainder after splits).
        -- For non-split charges this is the only recipient; for splits it's the primary.
        -- Tie-breaking: if two recipients have equal amounts, max_by picks arbitrarily.
        -- Per protocol spec, primary always gets amount - sum(splits) > any single split,
        -- so ties only occur in edge cases (e.g. equal 50/50 splits).
        lower(max_by(
            additional_chain_metadata:decoded_event_data:decoded_log:to::varchar,
            additional_chain_metadata:decoded_event_data:decoded_log:value::float
        )) as transfer_recipient,
        count(distinct lower(additional_chain_metadata:decoded_event_data:decoded_log:to::varchar)) as recipient_count,
        array_agg(distinct lower(additional_chain_metadata:decoded_event_data:decoded_log:to::varchar)) as all_recipients,
        sum(
            additional_chain_metadata:decoded_event_data:decoded_log:value::float
        ) as tip20_amount_raw
    from {{ ref('gold_tempo_events') }}
    where additional_chain_metadata:decoded_event_data:event_type::varchar = 'tip20_transfer'
        and lower(additional_chain_metadata:decoded_event_data:decoded_log:to::varchar) != '0xfeec000000000000000000000000000000000000'
        and lower(additional_chain_metadata:decoded_event_data:decoded_log:to::varchar) not like '0x20c0%'
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by transaction_hash
),

funded_pairs as (
    select distinct server_address, payer_address, funding_date
    from {{ ref('transform_mpp_funded_pairs') }}
),

base_txns as (
    select
        t.block_number,
        t.block_timestamp,
        t.block_date,
        t.transaction_hash,
        t.from_address as payer,
        tip20.transfer_recipient as recipient,
        tip20.recipient_count,
        tip20.all_recipients,
        tip20.recipient_count > 1 as is_split,
        tip20.token_address,
        tip20.tip20_amount_raw,
        (tip20.tip20_amount_raw / 1e6)::float as amount_usd,
        t.gas_used,
        t.tx_fee,
        t.chain,
        t.artemis_chain_id
    from mpp_txns t
    left join tip20_payments tip20 on t.transaction_hash = tip20.transaction_hash
    -- Exclude transactions with no TIP-20 payment or no identifiable recipient.
    where coalesce(tip20.tip20_amount_raw, 0) > 0
        and tip20.transfer_recipient is not null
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
    bt.recipient_count,
    bt.all_recipients,
    bt.is_split,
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
