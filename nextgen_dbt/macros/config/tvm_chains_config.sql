{#
    TVM chains configuration — single source of truth for chain inclusion
    in unified _all/ models and metadata recency tracking.

    Consumed by:
      - build_tvm_union_all_sql(fact_type) → generates UNION ALL across
        active chains for unified fact tables
      - int_metadata_recency.sql → generates per-chain stablecoin watermark
        rows for each consumer_model

    Each chain entry defines:
      - name:             Chain identifier (used in filtering and logging).
      - model_ref:        dbt-model prefix. Combined with fact_type to form
                          the ref() name — e.g., model_ref='gold_ton' +
                          fact_type='token_transfers' →
                          ref('gold_ton_token_transfers').
      - available_facts:  Which fact models exist for this chain (structural
                          truth — what can be wired).
      - enabled_facts:    Which fact types are active in unified tables
                          (operational toggle — must be a subset of
                          available_facts; validated at compile time).

    Fact-type vocabulary:
      - 'blocks'            — unfiltered block (workchain+shard+seqno) facts,
                              derived from transactions AVRO
      - 'transactions'      — unfiltered transaction facts
      - 'token_transfers'   — pre-decoded jetton transfer/mint/burn events
                              (TEP-74). Unfiltered universal feed — not
                              stablecoin-scoped. TON has no generic "events"
                              table; jetton events ARE the events.
      - 'native_transfers'  — unfiltered native TON transfers (message-level)

    Reserved for future (not in any chain yet):
      - 'events'            → TVM has no native "events" concept in ton-index.
                               Jetton events live under 'token_transfers'.
                               Slot intentionally left empty — do NOT alias.

    To add a new chain: add an entry with enabled_facts: []. No SQL edits needed.
    To enable a chain: move fact types from available_facts into enabled_facts.
    To disable a chain: set enabled_facts: [].
#}

{% macro tvm_chains_config() %}
  {% set chains = [
    {
      'name': 'ton',
      'model_ref': 'gold_ton',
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
