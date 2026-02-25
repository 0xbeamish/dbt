{{ config(
    enabled=false,
    group="avalanche"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- As of 2026-01, this model is disabled. The incremental logic has been
-- moved directly to the Gold layer (gold_avalanche_transactions.sql) for efficiency.
--
-- Rationale:
-- - Unlike Ethereum, Avalanche does not have genesis transactions requiring UNION
-- - Silver provided minimal transformation value (pass-through from Bronze)
-- - Gold now references Bronze directly, reducing pipeline complexity
-- - See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md
--
-- Migration: Gold layer now handles all incremental logic and schema standardization
-- ============================================================================

select null as deprecated
