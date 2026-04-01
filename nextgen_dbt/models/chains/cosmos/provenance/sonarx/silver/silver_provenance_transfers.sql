{{ config(
    enabled=false,
    group="provenance"
) }}

-- ============================================================================
-- NOT USED: Transfers are folded into events at the Silver layer
-- ============================================================================
-- Transfer data from bronze_provenance_transfers is LEFT JOINed into
-- silver_provenance_events and packed into additional_chain_metadata.decoded_event_data.
-- This follows the Tempo TIP-20 pattern where transfers enrich events rather
-- than existing as a separate fact type.
--
-- Raw and Bronze transfer models are retained as intermediates for the Silver JOIN.
-- ============================================================================

select null as not_used
