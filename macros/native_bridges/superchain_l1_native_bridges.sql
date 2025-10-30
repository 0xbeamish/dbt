{% macro get_superchain_l1_native_bridges(contract_address, chain) %}
select
    block_timestamp
    , transaction_hash as tx_hash
    , event_index
    , coalesce(decoded_log:"from"::string, decoded_log:"_from"::string) as depositor
    , coalesce(decoded_log:"to"::string, decoded_log:"_to"::string) as recipient
    , coalesce(decoded_log:"amount"::bigint, decoded_log:"_amount"::bigint) as amount_native
    , null as fee
    , case 
        when event_name = 'ERC20DepositInitiated' then coalesce(decoded_log:"_l1Token", decoded_log:"l1Token", decoded_log:"localToken")::string
        when event_name = 'ETHDepositInitiated' then  '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'
        when event_name = 'ERC20WithdrawalFinalized' then coalesce(decoded_log:"_l2Token", decoded_log:"l2Token", decoded_log:"remoteToken")::string
        when event_name = 'ETHWithdrawalFinalized' then '0x4200000000000000000000000000000000000006'
    end as src_token_address
    , case 
        when event_name = 'ERC20DepositInitiated' then coalesce(decoded_log:"remoteToken", decoded_log:"l2Token", decoded_log:"_l2Token")::string
        when event_name = 'ETHDepositInitiated' then '0x4200000000000000000000000000000000000006'
        when event_name = 'ERC20WithdrawalFinalized' then coalesce(decoded_log:"localToken", decoded_log:"l1Token", decoded_log:"_l2Token")::string
        when event_name = 'ETHWithdrawalFinalized' then '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'
    end as dst_token_address
    , case 
        when event_name = 'ERC20DepositInitiated' then 'ethereum'
        when event_name = 'ETHDepositInitiated' then 'ethereum'
        when event_name = 'ERC20WithdrawalFinalized' then '{{chain}}'
        when event_name = 'ETHWithdrawalFinalized' then '{{chain}}'
    end as source_chain
    , case 
        when event_name = 'ERC20DepositInitiated' then '{{chain}}'
        when event_name = 'ETHDepositInitiated' then '{{chain}}'
        when event_name = 'ERC20WithdrawalFinalized' then 'ethereum'
        when event_name = 'ETHWithdrawalFinalized' then  'ethereum'
    end as destination_chain
    , decoded_log
    , event_name
    , contract_address
    , case 
        when event_name = 'ERC20DepositInitiated' then 'deposit'
        when event_name = 'ETHDepositInitiated' then 'deposit'
        when event_name = 'ERC20WithdrawalFinalized' then 'withdrawal' 
        when event_name = 'ETHWithdrawalFinalized' then 'withdrawal'
    end as action
    , null as amount_adjusted
from {{ ref('fact_ethereum_decoded_events') }}
where
    contract_address = lower('{{ contract_address }}')
    and event_name in ('ETHDepositInitiated', 'ETHWithdrawalFinalized', 'ERC20DepositInitiated', 'ERC20WithdrawalFinalized')
    {% if is_incremental() %}

        and block_timestamp
        >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

    {% endif %}
{% endmacro %}

{% macro get_superchain_l1_portal_bridges(contract_address, chain) %}
select
    block_timestamp
    , tx_hash
    , trace_index as event_index
    , origin_from_address as depositor
    , origin_from_address as recipient
    , amount_precise_raw::bigint as amount_native
    , null as fee
    , case
        when (origin_from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e') or from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e')) 
        then '0x4200000000000000000000000000000000000006'
        else '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'
    end as src_token_address
    , case 
        when (origin_from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e') or from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e')) 
        then '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'
        else '0x4200000000000000000000000000000000000006'
    end as dst_token_address
    , case 
        when (origin_from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e') or from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e')) 
        then '{{chain}}'
        else 'ethereum'
    end as source_chain
    , case 
        when (origin_from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e') or from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e')) 
        then 'ethereum'
        else '{{chain}}'
    end as destination_chain
    , null as decoded_log
    ,  case
        when (origin_from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e') or from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e')) 
        then 'ETHDepositInitiated'
        else 'ETHWithdrawalFinalized' end as event_name
    , '0x49048044d57e1c92a77f79988d21fa8faf74e97e' as contract_address
    , case 
        when (origin_from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e') or from_address = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e')) 
        then 'withdrawal' 
        else 'deposit'
    end as action
    , amount_precise as amount_adjusted
from {{ source('ETHEREUM_FLIPSIDE', 'ez_native_transfers') }}
where
    lower(to_address) = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e')
    or 
    lower(from_address) = lower('0x49048044d57e1c92a77f79988d21fa8faf74e97e')
    {% if is_incremental() %}
        and block_timestamp >= (
            select dateadd('day', -3, max(block_timestamp))
            from {{ this }}
        )
    {% endif %}
{% endmacro %}
