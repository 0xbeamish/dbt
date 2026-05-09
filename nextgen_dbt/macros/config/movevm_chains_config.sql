{#
    MoveVM chains configuration — the single source of truth for chain inclusion in unified _all models.

    Each chain entry defines:
      - name: Chain identifier (used in filtering and logging)
      - model_ref: dbt model prefix (e.g., 'gold_aptos' → ref('gold_aptos_blocks'))
      - available_facts: Which Gold models exist for this chain (structural truth)
      - enabled_facts: Which fact types are active in unified tables (operational toggle)

    To add a new chain: add an entry with enabled_facts: []. No SQL edits needed.
    To enable a chain: move fact types from available_facts into enabled_facts.
    To disable a chain: set enabled_facts: [].
    enabled_facts must be a subset of available_facts.

    Note: MoveVM fact types include 'transfer_legs' — leg-level rows (one row per
    DepositEvent/WithdrawEvent) emitted by the Move coin / fungible-asset module.
    Aptos + Sui share this leg-level shape. The leg fact is the chain-_all
    substrate; pairing into one-row-per-transfer happens at core/movevm/
    (fact_movevm_token_transfers via build_movevm_leg_pair_reconstruction). Unlike
    Cosmos, MoveVM transfers get their own fact line because the source
    (FACT_TRANSFERS on Flipside) is already leg-level decoded — folding into events
    would round-trip through the FACT_EVENTS feed and lose the pre-decoded amounts.

    Related: macros/movevm/build_movevm_union_all_sql.sql (the leg-fact unioner)
    Related: macros/movevm/build_movevm_leg_pair_reconstruction.sql (legs → paired)
    Related: macros/config/gold_schema.sql (column definitions — 'movevm' key)
#}

{% macro movevm_chains_config() %}
  {% set chains = [
    {
      'name': 'aptos',
      'model_ref': 'gold_aptos',
      'available_facts': ['blocks', 'events', 'transactions', 'transfer_legs'],
      'enabled_facts': ['blocks', 'events', 'transactions', 'transfer_legs']
    }
  ] %}
  {{ return(chains) }}
{% endmacro %}
