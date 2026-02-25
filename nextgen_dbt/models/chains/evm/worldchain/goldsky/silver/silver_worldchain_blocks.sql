{{ config(
    enabled=false,
    group="worldchain"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- As of 2026-01, this model is disabled. The incremental logic has been
-- moved directly to the Gold layer (gold_worldchain_blocks.sql) for efficiency.
--
-- Rationale:
-- - All schema alignment (null columns) and block_burn now computed in Bronze
-- - Silver was just a pass-through with no transformation value
-- - Gold now references Bronze directly, reducing pipeline complexity
-- - See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md
--
-- Migration: Gold layer now handles all incremental logic
-- ============================================================================

select null as deprecated
