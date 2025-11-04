{% macro get_superchain_l2_native_bridges_flipside(chain) %}
    select
        block_timestamp
        , tx_hash
        , event_index
        , coalesce(decoded_log:"from"::string, decoded_log:"_from"::string) as depositor
        , coalesce(decoded_log:"to"::string, decoded_log:"_to"::string) as recipient
        , coalesce(decoded_log:"amount"::bigint, decoded_log:"_amount"::bigint) as amount_native
        , null as fee
        , case
            when event_name = 'WithdrawalInitiated' and  lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")) = '0xdeaddeaddeaddeaddeaddeaddeaddeaddead0000' then '0x4200000000000000000000000000000000000006'
            when event_name = 'WithdrawalInitiated' and  lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")) <> '0xdeaddeaddeaddeaddeaddeaddeaddeaddead0000' then lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token"))::string
            when event_name = 'DepositFinalized' and lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")) = '0x0000000000000000000000000000000000000000'
            then '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'
            when event_name = 'DepositFinalized' and lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")) <> '0x0000000000000000000000000000000000000000' then lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token"))::string
        end as src_token_address
        , case
            when event_name = 'DepositFinalized' and  lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")) = '0xdeaddeaddeaddeaddeaddeaddeaddeaddead0000' then '0x4200000000000000000000000000000000000006'
            when event_name = 'DepositFinalized' and  lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")) <> '0xdeaddeaddeaddeaddeaddeaddeaddeaddead0000' then lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token"))::string
            when event_name = 'WithdrawalInitiated' and lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")) = '0x0000000000000000000000000000000000000000'
            then '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'
            when event_name = 'WithdrawalInitiated' and lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")) <> '0x0000000000000000000000000000000000000000' then lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token"))::string
        end as dst_token_address
        , case
            when event_name = 'WithdrawalInitiated' then '{{chain}}'
            when event_name = 'DepositFinalized' then 'ethereum'
        end as source_chain
        , case
            when event_name = 'WithdrawalInitiated' then 'ethereum'
            when event_name = 'DepositFinalized' then '{{chain}}'
        end as destination_chain
        , decoded_log
        , event_name
        , contract_address
        , case
            when event_name = 'WithdrawalInitiated' then 'withdrawal'
            when event_name = 'DepositFinalized' then 'deposit'
        end as action
        , null as amount_adjusted
    from
    {% if chain == "optimism" %}
        {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
    {% endif %}
    where
        contract_address = lower('0x4200000000000000000000000000000000000010')
        and event_name in ('WithdrawalInitiated', 'DepositFinalized')
        {% if is_incremental() %}
            and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
{% endmacro %}


{% macro get_superchain_l2_native_bridges_goldsky(chain) %}
    with raw_data as (
        select
            block_timestamp
            , transaction_hash as tx_hash
            , event_index
            , coalesce(decoded_log:"from"::string, decoded_log:"_from"::string) as depositor
            , coalesce(decoded_log:"to"::string, decoded_log:"_to"::string) as recipient
            , TO_NUMERIC(coalesce(decoded_log:"amount", decoded_log:"_amount")) as amount_native
            , null as fee
            , case
                when event_name = 'WithdrawalInitiated' and  lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")) = '0xdeaddeaddeaddeaddeaddeaddeaddeaddead0000' then '0x4200000000000000000000000000000000000006'
                when event_name = 'WithdrawalInitiated' and  lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")) <> '0xdeaddeaddeaddeaddeaddeaddeaddeaddead0000' then lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")::string)
                when event_name = 'DepositFinalized' and lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")) = '0x0000000000000000000000000000000000000000'
                then '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'
                when event_name = 'DepositFinalized' and lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")) <> '0x0000000000000000000000000000000000000000' then lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token"))::string
            end as src_token_address
            , case
                when event_name = 'DepositFinalized' and  lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")) = '0xdeaddeaddeaddeaddeaddeaddeaddeaddead0000' then '0x4200000000000000000000000000000000000006'
                when event_name = 'DepositFinalized' and  lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")) <> '0xdeaddeaddeaddeaddeaddeaddeaddeaddead0000' then lower(coalesce(decoded_log:"_l2Token", decoded_log:"l2Token")::string)
                when event_name = 'WithdrawalInitiated' and lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")) = '0x0000000000000000000000000000000000000000'
                then '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'
                when event_name = 'WithdrawalInitiated' and lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")) <> '0x0000000000000000000000000000000000000000' then lower(coalesce(decoded_log:"_l1Token", decoded_log:"l1Token")::string)
            end as dst_token_address
            , case
                when event_name = 'WithdrawalInitiated' then '{{chain}}'
                when event_name = 'DepositFinalized' then 'ethereum'
            end as source_chain
            , case
                when event_name = 'WithdrawalInitiated' then 'ethereum'
                when event_name = 'DepositFinalized' then '{{chain}}'
            end as destination_chain
            , decoded_log
            , event_name
            , contract_address
            , case
                when event_name = 'WithdrawalInitiated' then 'withdrawal'
                when event_name = 'DepositFinalized' then 'deposit'
            end as action
            , null as amount_adjusted
        from {{ ref('fact_' ~ chain ~ '_decoded_events') }}
        where
            contract_address = lower('0x4200000000000000000000000000000000000010')
            and event_name in ('WithdrawalInitiated', 'DepositFinalized')
            {% if is_incremental() %}
                and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
            {% endif %}
    )
    select
        max(block_timestamp) as block_timestamp
        , tx_hash
        , event_index
        , max_by(depositor, block_timestamp) as depositor
        , max_by(recipient, block_timestamp) as recipient
        , max_by(amount_native, block_timestamp) as amount_native
        , max_by(fee, block_timestamp) as fee
        , max_by(src_token_address, block_timestamp) as src_token_address
        , max_by(dst_token_address, block_timestamp) as dst_token_address
        , max_by(source_chain, block_timestamp) as source_chain
        , max_by(destination_chain, block_timestamp) as destination_chain
        , max_by(decoded_log, block_timestamp) as decoded_log
        , max_by(event_name, block_timestamp) as event_name
        , max_by(contract_address, block_timestamp) as contract_address
        , max_by(action, block_timestamp) as action
        , max_by(amount_adjusted, block_timestamp) as amount_adjusted
    from raw_data
    group by tx_hash, event_index
{% endmacro %}
