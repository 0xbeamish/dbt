{#
    EVM chains configuration — the single source of truth for chain inclusion in unified _all models.

    Each chain entry defines:
      - name: Chain identifier (used in filtering and logging)
      - model_ref: dbt model prefix (e.g., 'gold_ethereum' → ref('gold_ethereum_blocks'))
      - enabled: Whether to include in UNION ALL (false = skipped with log message)
      - fact_types: Which fact tables this chain supports

    To add a new chain: add an entry below. No SQL edits needed.
    To enable/disable a chain: toggle the 'enabled' flag.

    Related: macros/sql_operations/build_evm_union_all_sql.sql (the consumer)
    Related: macros/config/gold_schema.sql (column definitions)
#}

{% macro evm_chains_config() %}
  {% set chains = [
    {'name': 'ethereum', 'model_ref': 'gold_ethereum', 'enabled': true, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'kaia', 'model_ref': 'gold_kaia', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'abstract', 'model_ref': 'gold_abstract', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions']},
    {'name': 'plasma', 'model_ref': 'gold_plasma', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'hyperevm', 'model_ref': 'gold_hyperevm', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'bsc', 'model_ref': 'gold_bsc', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'polygon', 'model_ref': 'gold_polygon', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'linea', 'model_ref': 'gold_linea', 'enabled': true, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'soneium', 'model_ref': 'gold_soneium', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions']},
    {'name': 'worldchain', 'model_ref': 'gold_worldchain', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'avalanche', 'model_ref': 'gold_avalanche', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'optimism', 'model_ref': 'gold_optimism', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'arbitrum', 'model_ref': 'gold_arbitrum', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'sei', 'model_ref': 'gold_sei', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'berachain', 'model_ref': 'gold_berachain', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions']},
    {'name': 'story', 'model_ref': 'gold_story', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions']},
    {'name': 'unichain', 'model_ref': 'gold_unichain', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions', 'traces']},
    {'name': 'ink', 'model_ref': 'gold_ink', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions', 'traces']},
    {'name': 'codex', 'model_ref': 'gold_codex', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions', 'traces']},
    {'name': 'gnosis', 'model_ref': 'gold_gnosis', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'celo', 'model_ref': 'gold_celo', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'monad', 'model_ref': 'gold_monad', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'tempo', 'model_ref': 'gold_tempo', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions']},
    {'name': 'plume', 'model_ref': 'gold_plume', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions']},
    {'name': 'tron', 'model_ref': 'gold_tron', 'enabled': false, 'fact_types': ['blocks', 'events', 'transactions']},
    {'name': 'base', 'model_ref': 'gold_base', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'zksync', 'model_ref': 'gold_zksync', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']},
    {'name': 'sonic', 'model_ref': 'gold_sonic', 'enabled': false, 'fact_types': ['blocks', 'events', 'traces', 'transactions']}
  ] %}
  {{ return(chains) }}
{% endmacro %}
