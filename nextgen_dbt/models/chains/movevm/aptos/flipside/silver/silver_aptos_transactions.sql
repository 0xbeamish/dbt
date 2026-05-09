{{ config(
    enabled=false,
    group="aptos"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer is pass-through for Aptos transactions
-- ============================================================================
-- Gold reads directly from Bronze. No enrichment JOIN needed — sender is
-- already at the tx level and tx_fee is computed at Bronze.
-- ============================================================================

select null as deprecated
