{#
    Event classification config — maps event_name to (event_category, event_type).

    event_category: Broad bucket for routing to downstream models
    event_type: Specific classification per signature

    Used by:
      - bronze_events_metadata (compute classification at ingest)
      - silver_events_metadata (included in attribute_hash → SCD2 propagation)
      - gold_events_metadata (pass through)
      - fact_evm_token_transfers (filter by event_category)

    To add a new classification: add an entry here. Change propagates through
    SCD2 → metadata_recency → decoded_events → token_transfers.
#}

{% macro event_classification_config() %}
  {%- set config = {
    'Transfer':       {'event_category': 'token_transfer', 'event_type': 'erc20_transfer'},
    'Issue':          {'event_category': 'token_transfer', 'event_type': 'nonstandard_mint'},
    'Redeem':         {'event_category': 'token_transfer', 'event_type': 'nonstandard_burn'},
    'Approval':       {'event_category': 'approval',       'event_type': 'single_approval'},
    'ApprovalForAll': {'event_category': 'approval',       'event_type': 'all_approval'},
    'Swap':           {'event_category': 'swap',            'event_type': 'generic_swap'}
  } -%}
  {{ return(config) }}
{% endmacro %}
