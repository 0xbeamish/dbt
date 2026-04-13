{{ config(materialized="incremental", unique_key="tx_id") }}
{% set max_timestamp = get_max_timestamp(this, "block_date") %}

with
    max_nonce as (
        select
            replace(
                json_extract_scalar(event_attributes, '$.attestation_id'), '"', ''
            ) as attestation_id,
            min(concat(block_height, tx_index)) as max_event_nonce
        from {{ source("INJECTIVE_NUMIA", "injective_message_events") }} ime
        where
            cast(
                replace(
                    json_extract_scalar(event_attributes, '$.event_nonce'), '"', ''
                ) as float64
            )
            > 0
            {% if is_incremental() %}
            and
                ime.block_timestamp
                >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
            {% endif %}
        group by attestation_id
    ),
    hash_attestation_id as (
        select distinct tx_hash, max_event_nonce, attestation_id
        from {{ source("INJECTIVE_NUMIA", "injective_message_events") }} ime
        inner join
            max_nonce mn
            on mn.attestation_id = replace(
                json_extract_scalar(event_attributes, '$.attestation_id'), '"', ''
            )
            and mn.max_event_nonce = concat(block_height, tx_index)
            {% if is_incremental() %}
            and
                ime.block_timestamp
                >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
            {% endif %}
    ),
    agg as (

        select
            tx_id,
            'injective' as source_chain,
            'ethereum' as destination_chain,
            timestamp_trunc(
                parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', itm.block_timestamp), day
            ) as block_date,
            coalesce(
                safe_cast(json_extract_scalar(message, '$.token_contract') as string),
                substr(
                    safe_cast(json_extract_scalar(message, '$.amount.denom') as string),
                    6
                )
            ) as token_contract,
            upper(
                coalesce(symbol, json_extract_scalar(message, '$.amount.denom'))
            ) as symbol,
            safe_cast(json_extract_scalar(message, '$.amount.amount') as float64)
            / power(10, token_exponent) as token_amount,
            safe_cast(json_extract_scalar(message, '$.amount.amount') as float64)
            / power(10, token_exponent)
            * cdp.shifted_token_price_usd as amount_usd,
            'peggy_outflows' as bridge_type
        from {{ source("INJECTIVE_NUMIA", "injective_tx_messages") }} itm
        left join
            {{ source("INJECTIVE", "ethereum_tokens") }} et
            on lower(et.address) = lower(
                regexp_replace(
                    json_extract_scalar(message, '$.amount.denom'), '^peggy', ''
                )
            )
        left join
            {{ ref("osmosis_asset_denoms") }} oad
            on lower(oad.token_symbol) = case
                when json_extract_scalar(message, '$.amount.denom') = 'inj'
                then 'inj'
                else lower(et.symbol)
            end
        left join
            {{ source("INJECTIVE", "coingecko_daily_prices") }} cdp
            on cdp.coingecko_id = oad.coingecko_id
            and date(
                timestamp_trunc(
                    parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', itm.block_timestamp), day
                )
            )
            = cdp.date
        where
            message_type like '/injective.peggy.v1.MsgSendToEth'
            and safe_cast(json_extract_scalar(message, '$.amount.amount') as float64)
            is not null
            and lower(oad.token_symbol) not in ('QNT', 'BAT', 'ENJ')
            {% if is_incremental() %}
            and
                timestamp(regexp_replace(substr(itm.block_timestamp, 1, 26), 'Z+', 'Z'))
                >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
            {% endif %}

        union all

        select distinct
            tx_id,
            'ethereum' as source_chain,
            'injective' as destination_chain,
            timestamp_trunc(
                parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', itm.block_timestamp), day
            ) as block_date,
            coalesce(
                safe_cast(json_extract_scalar(message, '$.token_contract') as string),
                substr(
                    safe_cast(json_extract_scalar(message, '$.amount.denom') as string),
                    6
                )
            ) as token_contract,
            upper(
                coalesce(symbol, json_extract_scalar(message, '$.amount.denom'))
            ) as symbol,
            safe_cast(json_extract_scalar(message, '$.amount') as float64)
            / power(10, token_exponent) as token_amount,
            safe_cast(json_extract_scalar(message, '$.amount') as float64)
            / power(10, token_exponent)
            * cdp.shifted_token_price_usd
            * 1 as amount_usd,
            'peggy_inflows' as bridge_type
        from {{ source("INJECTIVE_NUMIA", "injective_tx_messages") }} itm
        left join
            {{ source("INJECTIVE", "ethereum_tokens") }} et
            on lower(et.address)
            = lower(json_extract_scalar(message, '$.token_contract'))
        left join
            {{ ref("osmosis_asset_denoms") }} oad
            on lower(oad.token_symbol) = lower(et.symbol)
        left join
            {{ source("INJECTIVE", "coingecko_daily_prices") }} cdp
            on cdp.coingecko_id = oad.coingecko_id
            and date(
                timestamp_trunc(
                    parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', itm.block_timestamp), day
                )
            )
            = cdp.date
        inner join hash_attestation_id hid on hid.tx_hash = itm.tx_id
        where
            message_type like '/injective.peggy.v1.MsgDepositClaim'
            and safe_cast(json_extract_scalar(message, '$.amount') as float64)
            is not null
            and lower(oad.token_symbol) not in ('QNT', 'BAT', 'ENJ')
            {% if is_incremental() %}
            and
                timestamp(regexp_replace(substr(itm.block_timestamp, 1, 26), 'Z+', 'Z'))
                >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
            {% endif %}
    ),
    successful as (
        -- TODO: Exclude failed transactions upstream of the join
        select *
        from agg
        where
            tx_id not in (
                select
                    tx_id
                from {{ ref("injective_failed_transactions") }}
                where
                    1=1
                    {% if is_incremental() %}
                     AND block_timestamp
                        >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
                    {% endif %}
            )
    )
select DISTINCT *
from successful
where amount_usd is not null and block_date is not null
