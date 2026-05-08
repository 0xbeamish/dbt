{#
    NEARVM chains configuration — single source of truth for chain inclusion
    in unified _all/ models and metadata recency tracking.

    Consumed by:
      - build_nearvm_union_all_sql(fact_type) → generates UNION ALL across
        active chains for unified fact tables
      - int_metadata_recency.sql → generates per-chain watermark rows for
        each consumer_model

    Each chain entry defines:
      - name:             Chain identifier (used in filtering and logging).
      - model_ref:        dbt-model prefix. Combined with fact_type to form
                          the ref() name — e.g., model_ref='gold_near' +
                          fact_type='token_transfers' →
                          ref('gold_near_token_transfers').
      - available_facts:  Which fact models exist for this chain (structural
                          truth — what can be wired).
      - enabled_facts:    Which fact types are active in unified tables
                          (operational toggle — must be a subset of
                          available_facts; validated at compile time).

    Fact-type vocabulary for NEARVM (single family, modelled after SVM):
      - 'token_transfers'   — unfiltered NEP-141 + native-wrapped transfers
                              (Flipside FACT_TOKEN_TRANSFERS, TRANSFER_TYPE
                              ∈ {native, nep141})
      - 'native_transfers'  — unfiltered native NEAR transfers extracted
                              from EZ_ACTIONS (ACTION_NAME='Transfer',
                              TRANSFER_ACTION != 'Deposit')
      - 'transactions'      — unfiltered transaction facts
      - 'blocks'            — unfiltered block facts

    Reserved for future (not in any chain yet):
      - 'stablecoin_token_transfers'   — stablecoin-scoped NEP-141 transfers
      - 'stablecoin_address_balances'  — stablecoin-scoped daily balances

    To add a new chain (e.g., Aurora): append an entry with enabled_facts: [].
    To enable a chain: move fact types from available_facts into enabled_facts.
    To disable a chain: set enabled_facts: [].
#}

{% macro nearvm_chains_config() %}
  {% set chains = [
    {
      'name': 'near',
      'model_ref': 'gold_near',
      'available_facts': [
        'blocks',
        'transactions',
        'token_transfers',
        'native_transfers'
      ],
      'enabled_facts': [
        'blocks',
        'transactions',
        'token_transfers',
        'native_transfers'
      ]
    }
  ] %}
  {{ return(chains) }}
{% endmacro %}
