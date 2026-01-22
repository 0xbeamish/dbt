{{
    config(
        materialized="incremental",
        unique_key=["tx_hash", "event_index"],
        snowflake_warehouse="BRIDGE_MD",
    )
}}

with
    eth_deposits as (
        select
            block_timestamp,
            tx_hash,
            event_index,
            decoded_log:"sender"::string as depositor,
            decoded_log:"sender"::string as recipient,
            decoded_log:"amount" as amount,
            null as fee,
            '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2' as token_address,
            'ethereum' as source_chain,
            'starknet' as destination_chain
        from {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        where
            contract_address = lower('0xae0Ee0A63A2cE6BaeEFFE56e7714FB4EFE48D419')
            and event_name = 'LogDeposit'
            {% if is_incremental() %}

                and block_timestamp
                > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

            {% endif %}
    ),

    eth_withdraws as (
        select
            block_timestamp,
            tx_hash,
            event_index,
            decoded_log:"recipient"::string as depositor,
            decoded_log:"recipient"::string as recipient,
            decoded_log:"amount" as amount,
            null as fee,
            '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2' as token_address,
            'starknet' as source_chain,
            'ethereum' as destination_chain
        from {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        where
            contract_address = lower('0xae0Ee0A63A2cE6BaeEFFE56e7714FB4EFE48D419')
            and event_name = 'LogWithdrawal'
            {% if is_incremental() %}

                and block_timestamp
                > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

            {% endif %}
    ),

    erc20_bridges as (
        select distinct decoded_log:"fromAddress"::string as bridge_address
        from {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        where
            contract_address = lower('0xc662c410C0ECf747543f5bA90660f6ABeBD9C8c4')
            and event_name in ('LogMessageToL2', 'ConsumedMessageToL2')
    ),

    erc20_deposits as (
        select
            block_timestamp,
            tx_hash,
            event_index,
            from_address::string as depositor,
            from_address::string as recipient,
            raw_amount as amount,
            null as fee,
            contract_address as token_address,
            'ethereum' as source_chain,
            'starknet' as destination_chain
        from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        where
            to_address in (select * from erc20_bridges)
            {% if is_incremental() %}

                and block_timestamp
                > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

            {% endif %}
    ),

    erc20_withdraws as (
        select
            block_timestamp,
            tx_hash,
            event_index,
            to_address::string as depositor,
            to_address::string as recipient,
            raw_amount as amount,
            null as fee,
            contract_address as token_address,
            'starknet' as source_chain,
            'ethereum' as destination_chain
        from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
        where
            from_address in (select * from erc20_bridges)
            {% if is_incremental() %}

                and block_timestamp
                > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

            {% endif %}
    ),

    -- CCTP V2 Native USDC inflows to Starknet (domain 25)
    cctp_v2_usdc_inflows as (
        select
            block_timestamp,
            tx_hash,
            event_index,
            decoded_log:depositor::string as depositor,
            decoded_log:mintRecipient::string as recipient,
            decoded_log:amount::number as amount,
            null as fee,
            '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48' as token_address,  -- USDC on Ethereum
            'ethereum' as source_chain,
            'starknet' as destination_chain
        from {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
        where
            lower(contract_address) = lower('0x28b5a0e9c621a5badaa536219b3a228c8168cf5d')  -- CCTP V2 TokenMessenger
            and event_name = 'DepositForBurn'
            and decoded_log:destinationDomain::number = 25  -- Starknet
            {% if is_incremental() %}

                and block_timestamp
                > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

            {% endif %}
    ),

    -- CCTP V2 Native USDC outflows from Starknet (domain 25)
    cctp_v2_usdc_outflows as (
        select
            m.block_timestamp,
            m.tx_hash,
            m.event_index,
            m.decoded_log:mintRecipient::string as depositor,
            m.decoded_log:mintRecipient::string as recipient,
            m.decoded_log:amount::number as amount,
            null as fee,
            '0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48' as token_address,  -- USDC on Ethereum
            'starknet' as source_chain,
            'ethereum' as destination_chain
        from {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }} m
        join {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }} r
            on m.tx_hash = r.tx_hash
        where
            lower(m.contract_address) = lower('0x28b5a0e9c621a5badaa536219b3a228c8168cf5d')  -- CCTP V2 TokenMessenger
            and m.event_name = 'MintAndWithdraw'
            and lower(r.contract_address) = lower('0x81D40F21F12A8F0E3252Bccb954D722d4c464B64')  -- CCTP V2 MessageTransmitter
            and r.event_name = 'MessageReceived'
            and r.decoded_log:sourceDomain::number = 25  -- Starknet
            {% if is_incremental() %}

                and m.block_timestamp
                > (select dateadd('day', -3, max(block_timestamp)) from {{ this }})

            {% endif %}
    ),

    transfers as (
        select *
        from eth_deposits
        union
        select *
        from eth_withdraws
        union
        select *
        from erc20_deposits
        union
        select *
        from erc20_withdraws
        union
        select *
        from cctp_v2_usdc_inflows
        union
        select *
        from cctp_v2_usdc_outflows
    )

select
    block_timestamp,
    tx_hash,
    event_index,
    depositor,
    recipient,
    amount,
    fee,
    token_address,
    source_chain,
    destination_chain
from
    (
        select
            *,
            row_number() over (
                partition by tx_hash, event_index order by block_timestamp asc
            ) as row_number
        from transfers
    )
where row_number = 1
