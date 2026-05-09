{{ config(
    enabled=false,
    group="katana"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- Pattern adopted at onboarding (2026-04-24) following sei/dune precedent.
-- All incremental logic lives in Bronze (bronze_katana_events.sql); Gold is
-- a thin view that reads Bronze directly via the gold_columns macro.
--
-- Rationale:
-- - Silver provided minimal transformation value for Dune sources (pass-through
--   from Bronze — Dune already supplies tx_from/tx_to inside logs)
-- - Gold references Bronze directly, reducing pipeline complexity
--
-- Migration: Bronze handles all incremental logic + schema standardization
-- ============================================================================

select null as deprecated
