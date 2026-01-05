{% macro get_bananagun_trades(chain) %}

    {% if chain == 'solana' %}
        with transfers as (
            SELECT
                'SOLANA' AS chain,
                s.BLOCK_TIMESTAMP,
                s.TX_ID as transaction_hash,
                s.SWAPPER as trader_address,
                CASE
                    WHEN s.SWAP_FROM_SYMBOL = 'SOL' THEN s.SWAP_FROM_AMOUNT_USD
                    WHEN s.SWAP_TO_SYMBOL = 'SOL' THEN s.SWAP_TO_AMOUNT_USD
                    ELSE 0
                END as amount_in_usd,
                s.PROGRAM_ID as dex_platform,
                CASE
                    WHEN s.SWAP_FROM_SYMBOL = 'SOL' THEN 'Buy'
                    WHEN s.SWAP_TO_SYMBOL = 'SOL' THEN 'Sell'
                    ELSE 'Other'
                END as trade_type
            FROM
                {{ source('SOLANA_FLIPSIDE_DEFI', 'ez_dex_swaps') }} s
            WHERE EXISTS (
                SELECT 1
                FROM {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} ft
                WHERE ft.TX_ID = s.TX_ID
                AND ft.TX_TO IN (
                    '47hEzz83VFR23rLTEeVm9A7eFzjJwjvdupPPmX3cePqF',
                    '4BBNEVRgrxVKv9f7pMNE788XM1tt379X9vNjpDH2KCL7',
                    '8r2hZoDfk5hDWJ1sDujAi2Qr45ZyZw5EQxAXiMZWLKh2'
                )
                {% if is_incremental() %}
                    AND ft.BLOCK_TIMESTAMP > (SELECT max(block_timestamp) FROM {{ this }})
                {% endif %}
            )
            {% if is_incremental() %}
                AND s.BLOCK_TIMESTAMP > (SELECT max(block_timestamp) FROM {{ this }})
            {% endif %}
        )
        SELECT
            chain,
            BLOCK_TIMESTAMP,
            transaction_hash,
            trader_address,
            max(amount_in_usd) as amount_in_usd,
            dex_platform,
            max(trade_type) as trade_type
        FROM transfers
        GROUP BY chain, BLOCK_TIMESTAMP, transaction_hash, trader_address, dex_platform
            
    {% else%}
        SELECT
            '{{ chain }}' AS chain,
            t.BLOCK_TIMESTAMP,
            t.TX_HASH as transaction_hash,
            t.ORIGIN_FROM_ADDRESS as trader_address,
            CASE
                WHEN LOWER(t.token_in) in (
                    LOWER('0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'), -- wETH for Ethereum and L2s
                    LOWER('0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c') -- wBNB for BSC
                ) THEN t.AMOUNT_IN_USD
                ELSE t.AMOUNT_OUT_USD
            END as amount_in_usd,
            t.PLATFORM as dex_platform,
            CASE
                WHEN LOWER(t.token_in) in (
                    LOWER('0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2'), -- wETH for Ethereum and L2s
                    LOWER('0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c') -- wBNB for BSC
                ) THEN 'Buy'
                ELSE 'Sell'
            END as trade_type
        FROM
            {% if chain == 'base' %}
                {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t
            {% elif chain == 'blast' %}
                {{ source('BLAST_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t
            {% elif chain == 'ethereum' %}
                {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t
            {% elif chain == 'bsc' %}
                {{ source('BSC_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t
            {% endif %}
        WHERE EXISTS (
            SELECT 1
            FROM {{ ref('dim_bananagun_' ~ chain ~ '_contracts') }} c
            WHERE LOWER(t.ORIGIN_TO_ADDRESS) = LOWER(c.contract_address)
        )
        AND t.EVENT_INDEX = (
            SELECT MAX(EVENT_INDEX)
            FROM
                 {% if chain == 'base' %}
                    {{ source('BASE_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t2
                {% elif chain == 'blast' %}
                    {{ source('BLAST_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t2
                {% elif chain == 'ethereum' %}
                    {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t2
                {% elif chain == 'bsc' %}
                    {{ source('BSC_FLIPSIDE_DEFI', 'ez_dex_swaps') }} t2
                {% endif %}
            WHERE t2.TX_HASH = t.TX_HASH
        )

    {% endif %}

{% endmacro %}
