{{ config(enabled=false) }}

-- Silver layer: DISABLED (optimization pattern)
--
-- This model is intentionally disabled as part of the Medallion Architecture Optimization.
--
-- **Why disabled:**
-- - Celo traces have no genesis or tack-in files
-- - Silver would only pass through Bronze data without enrichment
-- - Direct Bronze → Gold path eliminates redundant intermediate table
-- - Reduces storage costs and simplifies data lineage
--
-- **Data flow:**
-- RAW → BRONZE → GOLD (Silver skipped)
--        ↑        ↑
--        |        └─ gold_celo_traces reads directly from bronze_celo_traces
--        └─ All transformations done here

select null as deprecated
