{#
    SVM chains configuration — the single source of truth for chain inclusion in unified _all models.

    Each chain entry defines:
      - name: Chain identifier (used in filtering and logging)
      - model_ref: dbt model prefix (e.g., 'gold_solana' -> ref('gold_solana_blocks'))
      - available_facts: Which Gold models exist for this chain (structural truth)
      - enabled_facts: Which fact types are active in unified tables (operational toggle)

    To add a new chain: add an entry with enabled_facts: []. No SQL edits needed.
    To enable a chain: move fact types from available_facts into enabled_facts.
    To disable a chain: set enabled_facts: [].
    enabled_facts must be a subset of available_facts.
#}

{% macro svm_chains_config() %}
  {% set chains = [
    {'name': 'solana', 'model_ref': 'gold_solana', 'available_facts': ['token_transfers', 'native_transfers', 'address_balances', 'transactions', 'blocks'], 'enabled_facts': ['token_transfers', 'native_transfers', 'address_balances', 'transactions', 'blocks']}
  ] %}
  {{ return(chains) }}
{% endmacro %}
