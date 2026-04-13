{{ config(materialized="table") }}
with
    inflows as (
        select distinct
            tx_id,
            json_extract_scalar(message, '$.packet.data.sender') as sender_receiver,
            timestamp_trunc(
                parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', block_timestamp), day
            ) as block_date,
            upper(
                substr(
                    json_extract_scalar(message, '$.packet.data.denom'),
                    regexp_instr(
                        json_extract_scalar(message, '$.packet.data.denom'), r'u'
                    )
                    + 1
                )
            ) as symbol,
            safe_cast(json_extract_scalar(message, '$.packet.data.amount') as float64)
            / power(10, token_exponent) as token_amount,
            safe_cast(json_extract_scalar(message, '$.packet.data.amount') as float64)
            / power(10, token_exponent)
            * cdp.shifted_token_price_usd as amount_usd,
            'ibc_inflows' as bridge_type
        from {{ source("INJECTIVE_NUMIA", "injective_tx_messages") }} itm
        inner join
            {{ ref("osmosis_asset_denoms") }} oad
            on lower(oad.token_symbol) = substr(
                json_extract_scalar(message, '$.packet.data.denom'),
                regexp_instr(json_extract_scalar(message, '$.packet.data.denom'), r'u')
                + 1
            )
        left join
            {{ source("INJECTIVE", "coingecko_daily_prices") }} cdp
            on cdp.coingecko_id = oad.coingecko_id
            and date(
                timestamp_trunc(
                    parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', block_timestamp), day
                )
            )
            = cdp.date
        where
            message_type like '/ibc.core.channel.v1.MsgRecvPacket'
            and safe_cast(
                json_extract_scalar(message, '$.packet.data.amount') as float64
            )
            is not null
            and itm.block_timestamp is not null
            and lower(oad.token_symbol) not in ('doki', 'nois')
    ),
    outflows as (
        select distinct
            tx_id,
            json_extract_scalar(message, '$.receiver') as sender_receiver,
            timestamp_trunc(
                parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', block_timestamp), day
            ) as block_date,
            upper(json_extract_scalar(message, '$.token.denom')) as symbol,
            safe_cast(json_extract_scalar(message, '$.token.amount') as float64)
            / power(10, token_exponent) as token_amount,
            safe_cast(json_extract_scalar(message, '$.token.amount') as float64)
            / power(10, token_exponent)
            * cdp.shifted_token_price_usd as amount_usd,
            'ibc_outflows' as bridge_type
        from {{ source("INJECTIVE_NUMIA", "injective_tx_messages") }} itm
        left join
            {{ ref("osmosis_asset_denoms") }} oad
            on lower(oad.token_symbol) = json_extract_scalar(message, '$.token.denom')
        left join
            {{ source("INJECTIVE", "coingecko_daily_prices") }} cdp
            on cdp.coingecko_id = oad.coingecko_id
            and date(
                timestamp_trunc(
                    parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', block_timestamp), day
                )
            )
            = cdp.date
        where
            message_type like '/ibc.applications.transfer.v1.MsgTransfer'
            and (
                regexp_extract(json_extract_scalar(message, '$.sender'), r'^[^\d]+')
                like 'inj'
                or regexp_extract(
                    json_extract_scalar(message, '$.receiver'), r'^[^\d]+'
                )
                like 'inj'
            )
            and json_extract_scalar(message, '$.token.denom') like 'inj'
            and safe_cast(json_extract_scalar(message, '$.token.amount') as float64)
            is not null
            and itm.block_timestamp is not null
            and cdp.shifted_token_price_usd is not null

        union all

        select distinct
            tx_id,
            json_extract_scalar(message, '$.receiver') as sender_receiver,
            timestamp_trunc(
                parse_timestamp('%Y-%m-%dT%H:%M:%E*S%Ez', itm.block_timestamp), day
            ) as block_date,
            upper(
                regexp_extract(
                    json_extract_scalar(event_attributes, '$.packet_data'),
                    '"denom":"[^\\"]*\\/[^\\"]*\\/u([^\\"]*)'
                )
            ) as symbol,
            safe_cast(json_extract_scalar(message, '$.token.amount') as float64)
            / power(10, token_exponent) as token_amount,
            safe_cast(json_extract_scalar(message, '$.token.amount') as float64)
            / power(10, token_exponent)
            * cdp.shifted_token_price_usd as amount_usd,
            'ibc_outflows' as bridge_type
        from {{ source("INJECTIVE_NUMIA", "injective_tx_messages") }} itm
        inner join
            {{ source("INJECTIVE_NUMIA", "injective_message_events") }} ime
            on itm.tx_id = ime.tx_hash
        left join
            {{ ref("osmosis_asset_denoms") }} oad
            on lower(oad.token_symbol) = regexp_extract(
                json_extract_scalar(event_attributes, '$.packet_data'),
                '"denom":"[^\\"]*\\/[^\\"]*\\/u([^\\"]*)'
            )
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
            event_type like 'send_packet'
            and message_type like '/ibc.applications.transfer.v1.MsgTransfer'
            and (
                regexp_extract(json_extract_scalar(message, '$.sender'), r'^[^\d]+')
                like 'inj'
                or regexp_extract(
                    json_extract_scalar(message, '$.receiver'), r'^[^\d]+'
                )
                like 'inj'
            )
            and json_extract_scalar(message, '$.token.denom') not like 'inj'
            and safe_cast(json_extract_scalar(message, '$.token.amount') as float64)
            is not null
            and itm.block_timestamp is not null
            and cdp.shifted_token_price_usd is not null
    ),
    unioned as (
        select *
        from inflows

        union all

        select *
        from outflows
    ),
    successful as (
        -- TODO: Exclude failed transactions upstream of the join
        select *
        from unioned
        where
            tx_id not in (select tx_id from {{ ref("injective_failed_transactions") }})
    )
select
    * except (sender_receiver),
    -- Determine source/dest chain
    case
        bridge_type
        when 'ibc_inflows'
        then
            case
                sender_receiver
                when 'andr'
                then 'andromeda'
                when 'cosmoscosmos'
                then 'cosmos'
                when 'cre'
                then 'crescent'
                when 'dym'
                then 'dymension'
                when 'inj'
                then 'injective'
                when 'orai'
                then 'oraichain'
                when 'osmo'
                then 'osmosis'
                when 'somm'
                then 'sommelier'
                when 'swth'
                then 'switcheo'
                when ' terra'
                then 'terra'
                when 'umee'
                then 'ux_chain'
                else regexp_extract(sender_receiver, r'^[^\d]+')
            end
        when 'ibc_outflows'
        then 'injective'
    end as source_chain,
    case
        bridge_type
        when 'ibc_inflows'
        then 'injective'
        when 'ibc_outflows'
        then
            case
                regexp_extract(sender_receiver, r'^[^\d]+')
                when 'andr'
                then 'andromeda'
                when 'cosmoscosmos'
                then 'cosmos'
                when 'cre'
                then 'crescent'
                when 'dym'
                then 'dymension'
                when 'inj'
                then 'injective'
                when 'orai'
                then 'oraichain'
                when 'osmo'
                then 'osmosis'
                when 'somm'
                then 'sommelier'
                when 'swth'
                then 'switcheo'
                when ' terra'
                then 'terra'
                when 'umee'
                then 'ux_chain'
                -- Handle nested receiver for Stride airdrop
                else
                    coalesce(
                        regexp_extract(
                            json_extract_scalar(
                                sender_receiver, '$.autopilot.receiver'
                            ),
                            r'^[^\d]+'
                        ),
                        regexp_extract(sender_receiver, r'^[^\d]+')
                    )
            end
    end as destination_chain,
from successful
where amount_usd is not null
