{{ config(
    enabled=false,
    group="aptos"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer is pass-through for Aptos events
-- ============================================================================
-- Gold reads directly from Bronze. MoveVM events are pre-decoded at Flipside
-- (event_type + event_data VARIANT). No attribute extraction or decoding
-- needed at Silver — contrast with cosmos where silver_provenance_events
-- flattens attributes JSON.
-- ============================================================================

select null as deprecated
