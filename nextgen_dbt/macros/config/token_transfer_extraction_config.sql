{#
    Token transfer extraction config — maps event_type to field extraction rules.

    Keyed by event_type (from event_classification_config).
    Each entry defines SQL expressions for from_address, to_address, and amount.

    Used by:
      - build_token_transfer_extraction() macro to generate CASE SQL
      - fact_evm_token_transfers (config-driven extraction)

    To add a new token transfer type:
      1. Add classification to event_classification_config()
      2. Add extraction rules here
      Change propagates through SCD2 → decoded_events → token_transfers.

    Override events (TIP-20, genesis): Transparent to extraction.
    decoded_log already has standardized {from, to, value} keys.
    Standard Transfer topic_0 → classified as erc20_transfer → extraction works normally.
#}

{% macro token_transfer_extraction_config() %}
  {%- set rules = {
    'erc20_transfer': {
      'from_expr': "decoded_log:\"from\"::string",
      'to_expr': "decoded_log:\"to\"::string",
      'amount_expr': "try_to_number(decoded_log:\"value\"::string)"
    },
    'nonstandard_mint': {
      'from_expr': "'0x0000000000000000000000000000000000000000'",
      'to_expr': "tx_from_address",
      'amount_expr': "try_to_number(decoded_log:\"amount\"::string)"
    },
    'nonstandard_burn': {
      'from_expr': "tx_from_address",
      'to_expr': "'0x0000000000000000000000000000000000000000'",
      'amount_expr': "try_to_number(decoded_log:\"_amount\"::string)"
    }
  } -%}
  {{ return(rules) }}
{% endmacro %}
