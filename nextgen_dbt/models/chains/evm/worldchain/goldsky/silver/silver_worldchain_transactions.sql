{{ config(
    enabled=false,
    group="worldchain"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- As of 2026-01, this model is disabled. The incremental logic has been
-- moved directly to the Gold layer (gold_worldchain_transactions.sql) for efficiency.
--
-- Rationale:
-- - Silver was just a pass-through from Bronze with no transformation value
-- - Gold now references Bronze directly, reducing pipeline complexity
-- - See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md
--
-- Migration: Gold layer now handles all incremental logic
-- Note: Silver events/traces join to Bronze transactions for tx address enrichment
-- ============================================================================

select null as deprecated
