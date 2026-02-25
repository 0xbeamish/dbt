{{ config(
    enabled=false,
    group="celo"
) }}

-- Silver layer: DISABLED (optimization pattern)
--
-- This model is intentionally disabled as part of the Medallion Architecture Optimization.
--
-- **Why disabled:**
-- - Celo blocks have no genesis transactions requiring UNION logic
-- - Silver would only pass through Bronze data without enrichment
-- - Direct Bronze → Gold path eliminates redundant intermediate table
-- - Reduces storage costs and simplifies data lineage
--
-- **Data flow:**
-- RAW → BRONZE → GOLD (Silver skipped)
--        ↑        ↑
--        |        └─ gold_celo_blocks reads directly from bronze_celo_blocks
--        └─ All transformations (lowercase, block_date, chain metadata) done here
--
-- **If you need to enable this layer in the future:**
-- 1. Set enabled=true in config above
-- 2. Add actual SELECT statement (e.g., select * from {{ ref("bronze_celo_blocks") }})
-- 3. Ensure gold_celo_blocks references this model instead of bronze_celo_blocks

select null as deprecated
