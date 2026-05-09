{#
    XRPL chains configuration — single source of truth for chain inclusion
    in unified `models/chains/xrpl/_all/` fact tables.

    Consumed by:
      - build_xrpl_union_all_sql(fact_type) → generates UNION ALL across
        active chains for unified fact tables
      - int_metadata_recency.sql (optional — once stablecoin detection is
        wired for XRPL) → generates per-chain stablecoin watermark rows

    Each chain entry defines:
      - name:             Chain identifier (used in filtering and logging).
      - model_ref:        dbt-model prefix. Combined with fact_type to form
                          the ref() name — e.g., model_ref='gold_ripple' +
                          fact_type='token_transfers' →
                          ref('gold_ripple_token_transfers').
      - available_facts:  Which fact models exist for this chain (structural
                          truth — what can be wired).
      - enabled_facts:    Which fact types are active in unified tables
                          (operational toggle — must be a subset of
                          available_facts; validated at compile time).

    Fact-type vocabulary (Phase 1 XRPL scope):
      - 'transactions'      — unfiltered XRPL transactions (all TRANSACTION_TYPEs)
      - 'token_transfers'   — unfiltered IOU + native-XRP value movements
                              from PRICED_TRANSFERS; stablecoin scoping is
                              applied downstream (labeled view / metrics mart)
      - 'address_balances'  — per-(account, token) end-of-day balance snapshots
                              from TOKEN_BALANCES

    XRPL is a non-VM, non-smart-contract ledger; there is no decoded_events
    concept, no bytecode, and no topic_0. We mirror the SVM 3-layer template
    (RAW → Bronze → Gold, no silver) since SonarX already ships pre-decoded
    value movements and typed transaction payloads.

    To add a new chain: add an entry with enabled_facts: []. No SQL edits needed.
    To enable a chain: move fact types from available_facts into enabled_facts.
    To disable a chain: set enabled_facts: [].
#}

{% macro xrpl_chains_config() %}
  {% set chains = [
    {
      'name': 'ripple',
      'model_ref': 'gold_ripple',
      'available_facts': [
        'transactions',
        'token_transfers',
        'address_balances'
      ],
      'enabled_facts': [
        'transactions',
        'token_transfers',
        'address_balances'
      ]
    }
  ] %}
  {{ return(chains) }}
{% endmacro %}
