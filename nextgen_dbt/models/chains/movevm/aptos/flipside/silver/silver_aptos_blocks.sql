{{ config(
    enabled=false,
    group="aptos"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer is pass-through for Aptos blocks
-- ============================================================================
-- Gold reads directly from Bronze. Blocks require no business-logic
-- enrichment on MoveVM — the leg-pair reconstruction is scoped to transfers.
-- ============================================================================

select null as deprecated
