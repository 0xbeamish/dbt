WITH l1_deposits AS (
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
        event_name as l1_event_name
    FROM {{ ref('fact_optimism_l1_bridge_transfers') }}
    WHERE action = 'deposit'
),

l2_deposits AS (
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
        event_name as l2_event_name
    FROM {{ ref('fact_optimism_l2_bridge_transfers') }}
    WHERE action = 'deposit'
),

-- Bridge mapping logic - matches L1 deposits to L2 deposits
bridge_mapping AS (
    SELECT 
        src_messaging_contract_address,
        dst_messaging_contract_address,
        l1.l1_tx_hash,
        l1.l1_event_index,
        l1.l1_block_timestamp,
        l1.depositor,
        l1.recipient,
        l1.amount_native,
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
        l1.depositor = l2.depositor
        AND l1.recipient = l2.recipient  
        AND l1.amount_native = l2.amount_native
        AND l1.dst_token_address = l2.src_token_address  -- L1 dst = L2 src for deposits
        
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

SELECT
    src_messaging_contract_address
    , dst_messaging_contract_address
    , l1_block_timestamp as src_block_timestamp
    , l2_block_timestamp as dst_block_timestamp
    , l1_tx_hash as src_transaction_hash
    , l2_tx_hash as dst_transaction_hash
    , l1_event_index as src_event_index
    , l2_event_index as dst_event_index
    , depositor
    , recipient
    , amount_native 
    , null as fee
    , l1_token_address as src_token_address
    , l2_token_address as dst_token_address
    , 'ethereum' as src_chain
    , 'optimism' as dst_chain
    -- Status flags
    , CASE 
        WHEN l2_tx_hash IS NOT NULL THEN 'completed'
        WHEN l1_block_timestamp < DATEADD('hour', -2, CURRENT_TIMESTAMP()) THEN 'failed_or_pending'
        ELSE 'pending'
    END as bridge_status
FROM bridge_mapping
WHERE mapping_rank = 1  -- Only keep the best match per L1 transaction
