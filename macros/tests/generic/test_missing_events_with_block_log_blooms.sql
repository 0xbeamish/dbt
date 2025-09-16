{% test test_missing_events_with_block_log_blooms(model, chain) %}

WITH bounds AS (
    SELECT 
        MIN(block_number) AS min_block, 
        MAX(block_number) AS max_block 
    FROM {{ ref('fact_' ~ chain ~ '_events') }}
),

all_blocks AS (
    SELECT 
        seq4() + b.min_block AS block_number 
    FROM bounds b, 
         TABLE(GENERATOR(ROWCOUNT => (b.max_block - b.min_block + 1)))
),

missing_blocks AS (
    SELECT 
        a.block_number 
    FROM all_blocks a 
    LEFT JOIN {{ ref('fact_' ~ chain ~ '_events') }} e 
        ON a.block_number = e.block_number 
    JOIN bounds b 
        ON a.block_number BETWEEN b.min_block AND b.max_block 
    WHERE e.block_number IS NULL 
    ORDER BY a.block_number
)

SELECT 
    mb.block_number,
    '{{ chain }}' AS chain,
    'Missing block with events in fact_{{ chain }}_events' AS error_message
FROM missing_blocks mb
WHERE mb.block_number IN (
    SELECT block_number 
    FROM {{ ref('fact_' ~ chain ~ '_blocks') }}
    WHERE transaction_count > 0 
      AND logs_bloom <> '0x00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000'
)

{% endtest %}