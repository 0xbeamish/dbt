-- ============================================================
-- LEGACY ORPHAN CLEANUP: token_transfers rows with non-token_transfer classification
-- ============================================================
-- For MANUAL execution only. Not automated.
-- Estimated scope: ~97M rows across 26 chains
--
-- Context: These rows predate the classification system. They were extracted
-- as token_transfers before the events_metadata dim existed. Now that the dim
-- classifies them as non-token_transfer (e.g., ERC-721 Transfer, Approval,
-- Swap), they are dead weight in the base table.
--
-- Impact: Views are UNAFFECTED -- vw_evm_token_transfers_enriched re-joins
-- to the dim with event_category = 'token_transfer', so orphans are already
-- invisible to downstream consumers. This cleanup removes storage waste.
--
-- Safety: Uses artemis_event_id (not topic_0) to avoid conflating dim entries.
-- The canonical ERC-20 Transfer (itc=2) is ALWAYS classified as token_transfer
-- in the current dim, so it will NEVER appear in the orphan set.
--
-- Related: #3581 (detection improvements), #3585 (orphan prevention), #3586 (this cleanup)
-- ============================================================

-- STEP 1: DRY RUN -- Count orphan rows by artemis_event_id and current classification
-- Run this first to understand the scope before deleting anything.

SELECT
    tt.chain,
    tt.topic_0,
    ed.artemis_event_id,
    ed.indexed_topic_count,
    ed.event_category as current_category,
    ed.event_name,
    COUNT(*) as orphan_count
FROM GOLD.EVM.TOKEN_TRANSFERS tt
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON tt.artemis_event_id = ed.artemis_event_id
    AND ed.is_current = TRUE
WHERE ed.event_category != 'token_transfer'
GROUP BY 1, 2, 3, 4, 5, 6
ORDER BY orphan_count DESC
LIMIT 100;


-- STEP 2: Total orphan count by chain
-- This gives the per-chain DELETE sizes for planning.

SELECT
    tt.chain,
    COUNT(*) as orphan_count
FROM GOLD.EVM.TOKEN_TRANSFERS tt
INNER JOIN GOLD.EVENTS_METADATA.EVENTS ed
    ON tt.artemis_event_id = ed.artemis_event_id
    AND ed.is_current = TRUE
WHERE ed.event_category != 'token_transfer'
GROUP BY 1
ORDER BY orphan_count DESC;


-- STEP 3: SAFETY CHECK -- Verify ERC-20 Transfer (itc=2) is NOT in orphan set
-- This MUST return 0 rows. If it returns any rows, STOP and investigate.

SELECT
    ed.artemis_event_id,
    ed.topic_zero,
    ed.indexed_topic_count,
    ed.event_category
FROM GOLD.EVENTS_METADATA.EVENTS ed
WHERE ed.topic_zero = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
  AND ed.indexed_topic_count = 2
  AND ed.is_current = TRUE
  AND ed.event_category != 'token_transfer';


-- STEP 4: DELETE by chain
-- Execute one chain at a time. Verify row counts match Step 2.
-- Use NEXTGEN_EVM_2XL warehouse for large chains (ethereum, polygon, bsc).
-- Chain scoping enables Snowflake to prune partitions via cluster key (artemis_chain_id, block_date).
--
-- IMPORTANT: Uncomment ONE block at a time, execute, verify count, then move to next chain.

-- USE WAREHOUSE NEXTGEN_EVM_2XL;

-- -- Template: replace <CHAIN> with each chain name from Step 2
-- DELETE FROM GOLD.EVM.TOKEN_TRANSFERS
-- WHERE chain = '<CHAIN>'
--   AND artemis_event_id IN (
--       SELECT DISTINCT ed.artemis_event_id
--       FROM GOLD.EVENTS_METADATA.EVENTS ed
--       WHERE ed.is_current = TRUE
--         AND ed.event_category != 'token_transfer'
--   );
