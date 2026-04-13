{{ config(materialized="incremental", unique_key="tx_hash") }}

{% set max_timestamp = get_max_timestamp(this, "block_timestamp") %}
{% set last_updated_timestamp = get_max_timestamp(this, "last_updated_timestamp") %}

with
    new_contracts as (
        select *
        from {{ source("INJECTIVE", "injective_contracts_v2") }}
    ),
    prices as (
        select date as date, shifted_token_price_usd as price
        from {{ source("INJECTIVE", "coingecko_daily_prices") }}
        where coingecko_id = 'injective-protocol'
    ),
    tx_rank as (
        select t.tx_hash, t.event_type
        from {{ source("INJECTIVE_NUMIA", "injective_message_events") }} t
        join
            (
                select
                    t2.tx_hash,
                    min(
                        case
                            when t2.event_type like 'message'
                            then 3
                            when t2.event_type like 'injective.exchange%'
                            then 1
                            when t2.event_type like 'execute'
                            then 2
                            else 4
                        end
                    ) as event_type
                from {{ source("INJECTIVE_NUMIA", "injective_message_events") }} as t2
                where
                    t2.tx_hash not in (
                        select
                            tx_id from {{ ref("injective_failed_transactions") }}
                        where
                            1=1
                            {% if is_incremental() %}
                             AND block_timestamp
                                >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
                            {% endif %}
                    )
                    {% if is_incremental() %}
                        and t2.block_timestamp
                        >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
                    {% endif %}
                group by 1
            ) p
            on t.tx_hash = p.tx_hash
            and (
                case
                    when t.event_type like 'message'
                    then 3
                    when t.event_type like 'injective.exchange%'
                    then 1
                    when t.event_type like 'execute'
                    then 2
                    else 4
                end
            )
            = p.event_type
            {% if is_incremental() %}
                and t.block_timestamp >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
            {% endif %}
    ),
    event_txns as (
        select distinct
            ime.tx_hash,
            max(
                case
                    when
                        tx_rank.event_type like 'message'
                        and json_extract_scalar(event_attributes, '$.module')
                        like 'exchange'
                    then 'helix'
                    when
                        tx_rank.event_type like 'message'
                        and json_extract_scalar(event_attributes, '$.module')
                        like 'insurance'
                    then 'insurance_fund'
                    when
                        tx_rank.event_type like 'message'
                        and json_extract_scalar(event_attributes, '$.module')
                        like 'bank'
                    then 'multi_asset_transfer'
                    when
                        tx_rank.event_type like 'message'
                        and json_extract_scalar(event_attributes, '$.module') like 'gov'
                    then 'governance'
                    when
                        tx_rank.event_type like 'message'
                        and json_extract_scalar(event_attributes, '$.module')
                        like 'staking'
                    then 'staking'
                    when
                        tx_rank.event_type like 'message'
                        and json_extract_scalar(event_attributes, '$.module')
                        like 'peggy'
                    then 'peggy'
                    when
                        (
                            tx_rank.event_type like 'message'
                            and json_extract_scalar(event_attributes, '$.module')
                            like 'ibc_client'
                        )
                        or tx_rank.event_type like 'send_packet'
                    then 'ibc_client'
                    when
                        tx_rank.event_type in (
                            'injective.exchange.v1beta1.EventCancelDerivativeOrder',
                            'injective.exchange.v1beta1.EventNewDerivativeOrders',
                            'injective.exchange.v1beta1.EventCancelSpotOrder',
                            'injective.exchange.v1beta1.EventNewSpotOrders',
                            'injective.exchange.v1beta1.EventOrderFail',
                            'injective.exchange.v1beta1.EventBatchSpotExecution',
                            'injective.exchange.v1beta1.EventSubaccountWithdraw',
                            'injective.exchange.v1beta1.EventSubaccountDeposit'
                        )
                    then 'helix'
                    when tx_rank.event_type like 'execute'
                    then json_extract_scalar(event_attributes, '$._contract_address')
                end
            ) as contract_address_1,
            max(block_timestamp) as block_timestamp,
            max(date(block_timestamp)) as raw_date,
            max(
                case
                    when ime.event_type like 'tx'
                    then json_extract_scalar(event_attributes, '$.fee_payer')
                    when ime.event_type like 'message'
                    then json_extract_scalar(event_attributes, '$.sender')
                end
            ) as from_address,
            max(
                case
                    when ime.event_type like 'tx'
                    then
                        safe_cast(
                            regexp_replace(
                                json_extract_scalar(event_attributes, '$.fee'),
                                'inj$',
                                ''
                            ) as float64
                        )
                end
            ) as gas_used
        from {{ source("INJECTIVE_NUMIA", "injective_message_events") }} ime
        inner join tx_rank on ime.tx_hash = tx_rank.tx_hash
        where
            1=1
            {% if is_incremental() %}
                and ime.block_timestamp >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
            {% endif %}
        group by 1
    ),
    event_txns_message as (
        select
            event_txns.tx_hash,
            event_txns.contract_address_1,
            event_txns.block_timestamp,
            event_txns.raw_date,
            event_txns.from_address,
            event_txns.gas_used,
            itm.message_type,
            case
                when
                    itm.message_type
                    = '/cosmos.distribution.v1beta1.MsgWithdrawDelegatorReward'
                then 'staking_delegator_reward'
                when itm.message_type = '/ibc.applications.transfer.v1.MsgTransfer'
                then 'ibc_transfers'
                when itm.message_type = '/cosmos.authz.v1beta1.MsgGrant'
                then 'authz_msg_grant'
                when
                    itm.message_type
                    = '/injective.exchange.v1beta1.MsgCreateDerivativeMarketOrder'
                then 'helix_derivative_market_order'
                when itm.message_type = '/cosmos.authz.v1beta1.MsgRevoke'
                then 'authz_revoke'
                when
                    itm.message_type
                    = '/injective.exchange.v1beta1.MsgCancelDerivativeOrder'
                then 'helix_msg_cancel'
                when
                    itm.message_type
                    = '/injective.exchange.v1beta1.MsgLiquidatePosition'
                then 'helix_liquidate_position'
                when
                    itm.message_type
                    = '/injective.exchange.v1beta1.MsgBatchUpdateOrders'
                then 'helix_batch_update'
                when
                    itm.message_type = '/injective.exchange.v1beta1.MsgExternalTransfer'
                then 'helix_msg_external'
                when
                    itm.message_type
                    = '/cosmos.distribution.v1beta1.MsgWithdrawValidatorCommission'
                then 'staking_commission'
                when itm.message_type = '/injective.auction.v1beta1.MsgBid'
                then 'auction'
                when
                    itm.message_type
                    = '/injective.exchange.v1beta1.MsgBatchCancelSpotOrders'
                then 'helix_spot_orders'
                when
                    itm.message_type
                    = '/injective.oracle.v1beta1.MsgRelayProviderPrices'
                then 'oracle_price'
                when
                    itm.message_type
                    = '/injective.exchange.v1beta1.MsgBatchCancelDerivativeOrders'
                then 'helix_batch_cancel'
                when
                    itm.message_type
                    = '/injective.exchange.v1beta1.MsgCreateDerivativeLimitOrder'
                then 'helix_derivative_limit_order'
                when itm.message_type = '/ibc.core.channel.v1.MsgRecvPacket'
                then 'ibc_msg_recv'
            end as contract_address_2
        from event_txns
        inner join
            {{ source("INJECTIVE_NUMIA", "injective_tx_messages") }} itm
            on event_txns.tx_hash = itm.tx_id
        {% if is_incremental() %}
            where
                timestamp(regexp_replace(substr(itm.block_timestamp, 1, 26), 'Z+', 'Z'))
                >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
        {% endif %}
    ),
    gas as (
        select tx_id, gas_used, gas_wanted
        from {{ source("INJECTIVE_NUMIA", "injective_transactions") }}
    )
select
    tx_hash,
    max(coalesce(contract_address_1, contract_address_2)) as contract_address,
    max(block_timestamp) as block_timestamp,
    max(raw_date) as raw_date,
    max(from_address) as from_address,
    max((gas.gas_used * 160000000) / 1e18) as gas_used,
    max((gas.gas_wanted * 160000000) / 1e18) as gas_wanted,
    max(ete.gas_used / 1e18) as tx_fee,
    max((ete.gas_used / 1e18) * price) as gas_usd,
    'injective' as chain,
    max(new_contracts.name) as name,
    max(new_contracts.app) as app,
    max(new_contracts.friendly_name) as friendly_name,
    max(new_contracts.sub_category) as sub_category,
    max(
        case
            when new_contracts.category is not null
            then new_contracts.category
            else null
        end
    ) as category,
    null as user_type,
    null as address_life_span,
    null as cur_total_txns,
    null as cur_distinct_to_address_count,
    null as probability,
    null as engagement_type,
    null as balance_usd,
    null as native_token_balance,
    null as stablecoin_balance,
    CAST(CURRENT_TIMESTAMP() AS DATETIME) AS last_updated_timestamp
from event_txns_message ete
left join
    new_contracts
    on lower(cast(new_contracts.address as string))
    = coalesce(lower(cast(ete.contract_address_1 as string)), lower(cast(ete.contract_address_2 as string)))
left join prices on ete.raw_date = prices.date
left join gas on ete.tx_hash = gas.tx_id
{% if is_incremental() %}
    where
        block_timestamp
        >= timestamp_sub('{{ max_timestamp }}', interval 5 day)
    or new_contracts.last_updated
        >= timestamp_sub('{{ last_updated_timestamp }}', interval 5 day)
{% endif %}
group by tx_hash
