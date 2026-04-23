{#
    SVM chains configuration — single source of truth for chain inclusion
    in unified _all/ models and metadata recency tracking.

    Consumed by:
      - build_svm_union_all_sql(fact_type) → generates UNION ALL across
        active chains for unified fact tables
      - int_metadata_recency.sql → generates per-chain stablecoin watermark
        rows for each consumer_model

    Each chain entry defines:
      - name:             Chain identifier (used in filtering and logging).
      - model_ref:        dbt-model prefix. Combined with fact_type to form
                          the ref() name — e.g., model_ref='gold_solana' +
                          fact_type='stablecoin_token_transfers' →
                          ref('gold_solana_stablecoin_token_transfers').
      - available_facts:  Which fact models exist for this chain (structural
                          truth — what can be wired).
      - enabled_facts:    Which fact types are active in unified tables
                          (operational toggle — must be a subset of
                          available_facts; validated at compile time).

    Fact-type vocabulary:
      - 'stablecoin_token_transfers'   — stablecoin-scoped SPL transfers
                                         (Phase 1 SVM scope)
      - 'stablecoin_address_balances'  — stablecoin-scoped daily balances
      - 'native_transfers'             — unfiltered native-asset transfers
                                         (gas token, e.g., SOL)
      - 'transactions'                 — unfiltered transaction facts
      - 'blocks'                       — unfiltered block/slot facts

    Reserved for future (not in any chain yet):
      - 'token_transfers'   → universal unfiltered SPL transfers
      - 'address_balances'  → universal unfiltered daily balances

    To add a new chain: add an entry with enabled_facts: []. No SQL edits needed.
    To enable a chain: move fact types from available_facts into enabled_facts.
    To disable a chain: set enabled_facts: [].
#}

{% macro svm_chains_config() %}
  {% set chains = [
    {
      'name': 'solana',
      'model_ref': 'gold_solana',
      'available_facts': [
        'stablecoin_token_transfers',
        'stablecoin_address_balances',
        'native_transfers',
        'transactions',
        'blocks'
      ],
      'enabled_facts': [
        'stablecoin_token_transfers',
        'stablecoin_address_balances',
        'native_transfers',
        'transactions',
        'blocks'
      ]
    }
  ] %}
  {{ return(chains) }}
{% endmacro %}
