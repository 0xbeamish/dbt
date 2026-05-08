{{ config(
    enabled=false,
    group="mantle"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer has been eliminated for this model
-- ============================================================================
-- Dune provides tx_to_address and tx_from_address in Bronze (no enrichment needed).
-- Gold references Bronze directly for efficiency.
-- See: documentation/analyses/MEDALLION_ARCHITECTURE_OPTIMIZATION.md
-- ============================================================================

select null as deprecated
