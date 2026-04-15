{#
    Cosmos chains configuration — the single source of truth for chain inclusion in unified _all models.

    Each chain entry defines:
      - name: Chain identifier (used in filtering and logging)
      - model_ref: dbt model prefix (e.g., 'gold_provenance' → ref('gold_provenance_blocks'))
      - available_facts: Which Gold models exist for this chain (structural truth)
      - enabled_facts: Which fact types are active in unified tables (operational toggle)

    To add a new chain: add an entry with enabled_facts: []. No SQL edits needed.
    To enable a chain: move fact types from available_facts into enabled_facts.
    To disable a chain: set enabled_facts: [].
    enabled_facts must be a subset of available_facts.

    Note: Cosmos transfers are not a separate fact type. Transfer data flows through
    raw_transfers → bronze_transfers and is folded into events at Silver via
    additional_chain_metadata.decoded_event_data (same pattern as Tempo TIP-20).

    Related: macros/cosmos/build_cosmos_union_all_sql.sql (the consumer)
    Related: macros/config/gold_schema.sql (column definitions)
#}

{% macro cosmos_chains_config() %}
  {% set chains = [
    {'name': 'provenance', 'model_ref': 'gold_provenance', 'available_facts': ['blocks', 'events', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']}
  ] %}
  {{ return(chains) }}
{% endmacro %}
