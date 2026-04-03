{#
    Token transfer extraction config — maps event_type to field extraction rules.

    Keyed by event_type (from event_classification_config). Each event_type that appears
    in the classification config with event_category = 'token_transfer' MUST have a
    matching entry here.

    Each entry defines SQL expressions for from_address, to_address, and amount.
    These expressions are embedded into CASE statements by build_token_transfer_extraction().

    Used by:
      - build_token_transfer_extraction() macro to generate CASE SQL
      - fact_evm_token_transfers (config-driven extraction)

    To add a new token transfer type:
      1. Add classification to event_classification_config() (by_signature tier)
      2. Add extraction rules here with the same event_type key
      Change propagates through SCD2 → decoded_events → token_transfers.

    ARCHITECTURE NOTE (interim):
    This config mirrors the classification config — same event_type keys, parallel structure.
    This is intentionally not DRY. The classification says WHAT an event is, this config says
    HOW to unpack it. Both must be updated in sync when adding new token transfer events.

    TODO: Consolidate into a VARIANT column on dim_events with per-event extraction
    metadata ({from_key, to_key, amount_key}). Token transfers would then read keys
    from the dim join at runtime via decoded_log[ed.extraction:from_key]::string.
    See GitHub Issue for full architecture plan.

    Override events (TIP-20, genesis, Tron): Transparent to extraction.
    Their decoded_log already has standardized {from, to, value} keys and uses the
    standard Transfer topic_0, so they flow through the erc20_transfer rule.

    NULL amount_raw: Rows with NULL extraction results are intentionally kept in
    fact_evm_token_transfers for observability. Downstream consumers must filter
    for calculations. The extraction_coverage test monitors NULL rates.
#}

{% macro token_transfer_extraction_config() %}
  {%- set rules = {
    'erc20_transfer': {
      'from_expr': "decoded_log:\"from\"::string",
      'to_expr': "decoded_log:\"to\"::string",
      'amount_expr': "try_to_number(decoded_log:\"value\"::string)"
    },
    'tether_nonstandard_mint': {
      'from_expr': "'0x0000000000000000000000000000000000000000'",
      'to_expr': "tx_from_address",
      'amount_expr': "try_to_number(decoded_log:\"_amount\"::string)"
    },
    'tether_nonstandard_burn': {
      'from_expr': "tx_from_address",
      'to_expr': "'0x0000000000000000000000000000000000000000'",
      'amount_expr': "try_to_number(decoded_log:\"_amount\"::string)"
    },
    'compound_nonstandard_mint': {
      'from_expr': "'0x0000000000000000000000000000000000000000'",
      'to_expr': "decoded_log:\"account\"::string",
      'amount_expr': "try_to_number(decoded_log:\"amount\"::string)"
    },
    'eip223_transfer': {
      'from_expr': "decoded_log:\"_from\"::string",
      'to_expr': "decoded_log:\"_to\"::string",
      'amount_expr': "try_to_number(decoded_log:\"_amount\"::string)"
    },
  } -%}
  {{ return(rules) }}
{% endmacro %}
