{#
    EVM chains configuration — the single source of truth for chain inclusion in unified _all models.

    Each chain entry defines:
      - name: Chain identifier (used in filtering and logging)
      - model_ref: dbt model prefix (e.g., 'gold_ethereum' → ref('gold_ethereum_blocks'))
      - available_facts: Which Gold models exist for this chain (structural truth)
      - enabled_facts: Which fact types are active in unified tables (operational toggle)

    To add a new chain: add an entry with enabled_facts: []. No SQL edits needed.
    To enable a chain: move fact types from available_facts into enabled_facts.
    To disable a chain: set enabled_facts: [].
    enabled_facts must be a subset of available_facts.

    Related: macros/sql_operations/build_evm_union_all_sql.sql (the consumer)
    Related: macros/config/gold_schema.sql (column definitions)
#}

{% macro evm_chains_config() %}
  {% set chains = [
    {'name': 'ethereum',   'model_ref': 'gold_ethereum',   'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'linea',      'model_ref': 'gold_linea',      'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'abstract',   'model_ref': 'gold_abstract',   'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'codex',      'model_ref': 'gold_codex',      'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'ink',        'model_ref': 'gold_ink',        'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'plume',      'model_ref': 'gold_plume',      'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'soneium',    'model_ref': 'gold_soneium',    'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'story',      'model_ref': 'gold_story',      'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': []},
    {'name': 'unichain',   'model_ref': 'gold_unichain',   'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'arbitrum',   'model_ref': 'gold_arbitrum',   'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'avalanche',  'model_ref': 'gold_avalanche',  'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'base',       'model_ref': 'gold_base',       'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'berachain',  'model_ref': 'gold_berachain',  'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'bsc',        'model_ref': 'gold_bsc',        'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'celo',       'model_ref': 'gold_celo',       'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'gnosis',     'model_ref': 'gold_gnosis',     'available_facts': [],                                               'enabled_facts': []},
    {'name': 'hyperevm',   'model_ref': 'gold_hyperevm',   'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'kaia',       'model_ref': 'gold_kaia',       'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'monad',      'model_ref': 'gold_monad',      'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'optimism',   'model_ref': 'gold_optimism',   'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'plasma',     'model_ref': 'gold_plasma',     'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'polygon',    'model_ref': 'gold_polygon',    'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'sei',        'model_ref': 'gold_sei',        'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'sonic',      'model_ref': 'gold_sonic',      'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'tempo',      'model_ref': 'gold_tempo',      'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'tron',       'model_ref': 'gold_tron',       'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'worldchain', 'model_ref': 'gold_worldchain', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'zksync',     'model_ref': 'gold_zksync',     'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']}
  ] %}
  {{ return(chains) }}
{% endmacro %}


{#
    Chains enabled for token_transfers processing.

    Separate rollout from decoded_events — validate decoded_events
    for a chain before enabling token_transfers.

    Runtime override: --vars '{"only_run_chains": ["tempo"]}'
    To enable a new chain: add it to the list and run token_transfers.
#}

{% macro token_transfers_enabled_chains() %}
  {{ return(['tempo', 'codex', 'plume', 'unichain', 'hyperevm', 'monad', 'linea', 'plasma', 'abstract']) }}
{% endmacro %}
