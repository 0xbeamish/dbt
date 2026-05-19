
{% macro combine_l1_l2_transfers(chain) %}
WITH
price as ({{ get_multiple_coingecko_price_with_latest('ethereum') }})
, token_volume_and_mcap as (
    select date, contract_address, max(market_cap) as market_cap, max(h24_volume) as h24_volume
    from (
        select
            g.date,
            m.contract_address,
            g.shifted_token_market_cap as market_cap,
            g.shifted_token_h24_volume_usd as h24_volume
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }} g
        inner join {{ ref('dim_coingecko_token_map') }} m
            on g.coingecko_id = m.coingecko_token_id
        where m.chain = 'ethereum'

        union all

        select
            dateadd('day', -1, to_date(sysdate())) as date,
            m.contract_address,
            r.token_market_cap as market_cap,
            r.token_total_volume as h24_volume
        from {{ ref("fact_coingecko_token_realtime_data") }} r
        inner join {{ ref('dim_coingecko_token_map') }} m
            on r.token_id = m.coingecko_token_id
        where m.chain = 'ethereum'

        union all

        select
            to_date(sysdate()) as date,
            m.contract_address,
            r.token_market_cap as market_cap,
            r.token_total_volume as h24_volume
        from {{ ref("fact_coingecko_token_realtime_data") }} r
        inner join {{ ref('dim_coingecko_token_map') }} m
            on r.token_id = m.coingecko_token_id
        where m.chain = 'ethereum'
    )
    group by date, contract_address
)
, l2_withdrawals AS (
    SELECT 
        contract_address as dst_messaging_contract_address,
        block_timestamp as l2_block_timestamp,
        tx_hash as l2_tx_hash,
        event_index as l2_event_index,
        depositor,
        recipient,
        amount_native,
        src_token_address,
        dst_token_address,
        action,
        event_name as l2_event_name,
        amount_adjusted as artemis_amount_adjusted
    FROM {{ ref('fact_' ~ chain ~ '_l2_bridge_transfers') }}
    WHERE action = 'withdrawal'
)
, l1_withdrawals AS (
    SELECT 
        contract_address as src_messaging_contract_address,
        block_timestamp as l1_block_timestamp,
        tx_hash as l1_tx_hash,
        event_index as l1_event_index,
        depositor,
        recipient,
        amount_native,
        src_token_address,
        dst_token_address,
        action,
        event_name as l1_event_name,
        amount_adjusted as artemis_amount_adjusted
    FROM {{ ref('fact_' ~ chain ~ '_l1_bridge_transfers') }}
    WHERE action = 'withdrawal'
)
, l1_deposits AS (
    SELECT 
        contract_address as src_messaging_contract_address,
        block_timestamp as l1_block_timestamp,
        tx_hash as l1_tx_hash,
        event_index as l1_event_index,
        depositor,
        recipient,
        amount_native,
        src_token_address,
        dst_token_address,
        action,
        event_name as l1_event_name,
        amount_adjusted as artemis_amount_adjusted
    FROM {{ ref('fact_' ~ chain ~ '_l1_bridge_transfers') }}
    WHERE action = 'deposit'
)
, l2_deposits AS (
    SELECT 
        contract_address as dst_messaging_contract_address,
        block_timestamp as l2_block_timestamp,
        tx_hash as l2_tx_hash,
        event_index as l2_event_index,
        depositor,
        recipient,
        amount_native,
        src_token_address,
        dst_token_address,
        action,
        event_name as l2_event_name,
        amount_adjusted as artemis_amount_adjusted
    FROM {{ ref('fact_' ~ chain ~ '_l2_bridge_transfers') }}
    WHERE action = 'deposit'
)
-- Bridge mapping logic - matches L1 deposits to L2 deposits
, bridge_deposit_mapping AS (
    SELECT 
        src_messaging_contract_address,
        dst_messaging_contract_address,
        l1.l1_tx_hash,
        l1.l1_event_index,
        l1.l1_block_timestamp,
        l1.depositor,
        l1.recipient,
        l1.amount_native,
        coalesce(l1.artemis_amount_adjusted, l2.artemis_amount_adjusted) as artemis_amount_adjusted,
        l1.src_token_address as l1_token_address,
        l1.dst_token_address as l2_token_address,
        l1.l1_event_name,
        
        -- L2 transaction details
        l2.l2_tx_hash,
        l2.l2_event_index,
        l2.l2_block_timestamp,
        l2.l2_event_name,
        
        -- Time difference (deposits usually complete within minutes)
        DATEDIFF('second', l1.l1_block_timestamp, l2.l2_block_timestamp) as time_diff_seconds,
        
        -- Ranking to handle potential duplicates (closest time match wins)
        ROW_NUMBER() OVER (
            PARTITION BY l1.l1_tx_hash, l1.l1_event_index 
            ORDER BY ABS(DATEDIFF('second', l1.l1_block_timestamp, l2.l2_block_timestamp))
        ) as mapping_rank
        
    FROM l1_deposits l1
    LEFT JOIN l2_deposits l2 ON (
        -- Core matching criteria (same as SDK logic)
        lower(l1.depositor) = lower(l2.depositor)
        AND lower(l1.recipient) = lower(l2.recipient)
        AND l1.amount_native = l2.amount_native
        AND l1.dst_token_address = l2.dst_token_address  -- L1 dst = L2 src for deposits
        
        -- Time window constraint (deposits typically complete within 10 minutes)
        AND l2.l2_block_timestamp >= l1.l1_block_timestamp
        AND l2.l2_block_timestamp <= DATEADD('minute', 15, l1.l1_block_timestamp)
        
        -- Token type consistency check
        AND (
            (l1.l1_event_name = 'ETHDepositInitiated' AND l2.l2_event_name = 'DepositFinalized' AND l2.src_token_address = '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2')
            OR 
            (l1.l1_event_name = 'ERC20DepositInitiated' AND l2.l2_event_name = 'DepositFinalized' AND l2.src_token_address != '0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2')
        )
    )
)
-- Bridge mapping logic - matches L1 deposits to L2 deposits
, bridge_withdrawal_mapping AS (
    SELECT 
        src_messaging_contract_address,
        dst_messaging_contract_address,
        l1.l1_tx_hash,
        l1.l1_event_index,
        l1.l1_block_timestamp,
        l1.depositor,
        l1.recipient,
        l1.amount_native,
        coalesce(l1.artemis_amount_adjusted, l2.artemis_amount_adjusted) as artemis_amount_adjusted,
        l1.dst_token_address as l1_token_address,
        l1.src_token_address as l2_token_address,
        l1.l1_event_name,
        
        -- L2 transaction details
        l2.l2_tx_hash,
        l2.l2_event_index,
        l2.l2_block_timestamp,
        l2.l2_event_name,
        
        -- Time difference (deposits usually complete within minutes)
        DATEDIFF('second', l1.l1_block_timestamp, l2.l2_block_timestamp) as time_diff_seconds,
        
        -- Ranking to handle potential duplicates (closest time match wins)
        ROW_NUMBER() OVER (
            PARTITION BY l1.l1_tx_hash, l1.l1_event_index 
            ORDER BY ABS(DATEDIFF('second', l1.l1_block_timestamp, l2.l2_block_timestamp))
        ) as mapping_rank
        
    FROM l1_withdrawals l1
    LEFT JOIN l2_withdrawals l2 ON (
        -- Core matching criteria (same as SDK logic)
        lower(l1.depositor) = lower(l2.depositor)
        AND lower(l1.recipient) = lower(l2.recipient)
        AND l1.amount_native = l2.amount_native
        AND l1.dst_token_address = l2.dst_token_address  -- L1 dst = L2 src for deposits
        
        -- Time window constraint (deposits typically complete within 10 minutes)
        AND l2.l2_block_timestamp <= DATEADD('day', 10, l1.l1_block_timestamp) 
        AND l1.l1_block_timestamp >= l2.l2_block_timestamp 
                -- Token type consistency check
        AND (
            (l1.l1_event_name = 'ETHWithdrawalFinalized' AND l2.l2_event_name = 'WithdrawalInitiated' AND l2.src_token_address = '0x4200000000000000000000000000000000000006')
            OR 
            (l1.l1_event_name = 'ERC20WithdrawalFinalized' AND l2.l2_event_name = 'WithdrawalInitiated' AND l2.src_token_address != '0x4200000000000000000000000000000000000006')
        )
    )
)
, deposits AS (
    SELECT
        l1_block_timestamp as block_timestamp
        , src_messaging_contract_address
        , dst_messaging_contract_address
        , l1_block_timestamp as src_block_timestamp
        , l2_block_timestamp as dst_block_timestamp
        , l1_tx_hash as transaction_hash
        , l1_tx_hash as src_transaction_hash
        , l2_tx_hash as dst_transaction_hash
        , l1_event_index as event_index
        , l1_event_index as src_event_index
        , l2_event_index as dst_event_index
        , depositor
        , recipient
        , amount_native
        , coalesce(artemis_amount_adjusted, amount_native / POW(10, decimals)) as amount_adjusted
        {# DQ guard: null out amount_usd for suspected price errors.
           25x volume cap: Jan-May 2026 backtest shows 12 false positives, all <$500K (micro-cap tokens with <$300/day volume). Zero false positives above $500K. #}
        , case
            when tvmc.h24_volume > 0
                and coalesce(artemis_amount_adjusted, amount_native / POW(10, decimals)) * prices.price > 25 * tvmc.h24_volume
            then null
            when tvmc.market_cap > 0
                and coalesce(artemis_amount_adjusted, amount_native / POW(10, decimals)) * prices.price > tvmc.market_cap
            then null
            else coalesce(artemis_amount_adjusted, amount_native / POW(10, decimals)) * prices.price
        end as amount_usd
        , null as fee
        , l1_token_address as origin_token
        , l2_token_address as destination_token
        , l1_token_address as token_address
        , 'ethereum' as source_chain
        , '{{ chain }}' as destination_chain
        , coalesce(prices.price, 0) as price_usd
        , symbol as source_token_symbol
        , symbol as destination_token_symbol
        , decimals
    FROM bridge_deposit_mapping
    left join price as prices on bridge_deposit_mapping.l1_token_address = prices.contract_address and to_date(bridge_deposit_mapping.l1_block_timestamp) = prices.date
    left join token_volume_and_mcap as tvmc on bridge_deposit_mapping.l1_token_address = tvmc.contract_address and to_date(bridge_deposit_mapping.l1_block_timestamp) = tvmc.date
    WHERE mapping_rank = 1  -- Only keep the best match per L1 transaction
)
, withdrawals as (
    SELECT
    l1_block_timestamp as block_timestamp
    , src_messaging_contract_address
    , dst_messaging_contract_address
    , l1_block_timestamp as src_block_timestamp
    , l2_block_timestamp as dst_block_timestamp
    , l1_tx_hash as transaction_hash
    , l1_tx_hash as src_transaction_hash
    , l2_tx_hash as dst_transaction_hash
    , l1_event_index as event_index
    , l1_event_index as src_event_index
    , l2_event_index as dst_event_index
    , depositor
    , recipient
    , amount_native
    , coalesce(artemis_amount_adjusted, amount_native / POW(10, decimals)) as amount_adjusted
    {# DQ guard: same filter as deposits CTE above #}
    , case
        when tvmc.h24_volume > 0
            and coalesce(artemis_amount_adjusted, amount_native / POW(10, decimals)) * prices.price > 25 * tvmc.h24_volume
        then null
        when tvmc.market_cap > 0
            and coalesce(artemis_amount_adjusted, amount_native / POW(10, decimals)) * prices.price > tvmc.market_cap
        then null
        else coalesce(artemis_amount_adjusted, amount_native / POW(10, decimals)) * prices.price
    end as amount_usd
    , null as fee
    , l2_token_address as origin_token
    , l1_token_address as destination_token
    , l1_token_address as token_address
    , '{{ chain }}' as source_chain
    , 'ethereum' as destination_chain
    , coalesce(prices.price, 0) as price_usd
    , symbol as source_token_symbol
    , symbol as destination_token_symbol
    , decimals
FROM bridge_withdrawal_mapping
left join price as prices on bridge_withdrawal_mapping.l1_token_address = prices.contract_address and to_date(bridge_withdrawal_mapping.l1_block_timestamp) = prices.date
left join token_volume_and_mcap as tvmc on bridge_withdrawal_mapping.l1_token_address = tvmc.contract_address and to_date(bridge_withdrawal_mapping.l1_block_timestamp) = tvmc.date
WHERE mapping_rank = 1  -- Only keep the best match per L1 transaction
),
all_transfers AS (
    SELECT * FROM deposits
    UNION ALL
    SELECT * FROM withdrawals
)
SELECT
    block_timestamp,
    max_by(src_messaging_contract_address, block_timestamp) as src_messaging_contract_address,
    max_by(dst_messaging_contract_address, block_timestamp) as dst_messaging_contract_address,
    max(src_block_timestamp) as src_block_timestamp,
    max(dst_block_timestamp) as dst_block_timestamp,
    transaction_hash,
    max_by(src_transaction_hash, block_timestamp) as src_transaction_hash,
    max_by(dst_transaction_hash, block_timestamp) as dst_transaction_hash,
    event_index,
    max_by(src_event_index, block_timestamp) as src_event_index,
    max_by(dst_event_index, block_timestamp) as dst_event_index,
    max_by(depositor, block_timestamp) as depositor,
    max_by(recipient, block_timestamp) as recipient,
    max(amount_native) as amount_native,
    max(amount_adjusted) as amount_adjusted,
    max(amount_usd) as amount_usd,
    max(fee) as fee,
    max_by(origin_token, block_timestamp) as origin_token,
    max_by(destination_token, block_timestamp) as destination_token,
    max_by(token_address, block_timestamp) as token_address,
    max_by(source_chain, block_timestamp) as source_chain,
    max_by(destination_chain, block_timestamp) as destination_chain,
    max(price_usd) as price_usd,
    max_by(source_token_symbol, block_timestamp) as source_token_symbol,
    max_by(destination_token_symbol, block_timestamp) as destination_token_symbol,
    max(decimals) as decimals
FROM
    all_transfers
GROUP BY 
transaction_hash
, block_timestamp
, event_index
{% endmacro %}
