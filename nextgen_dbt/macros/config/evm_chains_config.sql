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
    {'name': 'mantle',     'model_ref': 'gold_mantle',     'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'abstract',   'model_ref': 'gold_abstract',   'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'codex',      'model_ref': 'gold_codex',      'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'ink',        'model_ref': 'gold_ink',        'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'plume',      'model_ref': 'gold_plume',      'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'soneium',    'model_ref': 'gold_soneium',    'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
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
    {'name': 'katana',     'model_ref': 'gold_katana',     'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'monad',      'model_ref': 'gold_monad',      'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'optimism',   'model_ref': 'gold_optimism',   'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'plasma',     'model_ref': 'gold_plasma',     'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'polygon',    'model_ref': 'gold_polygon',    'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'sei',        'model_ref': 'gold_sei',        'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'sonic',      'model_ref': 'gold_sonic',      'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'tempo',      'model_ref': 'gold_tempo',      'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'tron',       'model_ref': 'gold_tron',       'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'worldchain', 'model_ref': 'gold_worldchain', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'zksync',     'model_ref': 'gold_zksync',     'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'transactions']},
    {'name': 'stable',    'model_ref': 'gold_stable',    'available_facts': ['blocks', 'events', 'transactions'],           'enabled_facts': ['blocks', 'events', 'transactions']}
  ] %}
  {{ return(chains) }}
{% endmacro %}


{# token_transfers_enabled_chains() — REMOVED
   All 26 chains enabled as of 2026-03-27. Token transfers now processes all chains
   in fact_evm_decoded_events with event_category = 'token_transfer' by default.
   Use only_run_chains var to restrict at runtime: --vars '{"only_run_chains": ["tempo"]}'
#}


{# native_transfers_enabled_chains() — rollout gate for fact_evm_native_transfers.
   Controls which chains are processed by default (when only_run_chains is not set).
   Starts restrictive (ethereum only to validate PR #3769), expands as each chain is validated.
   Override at runtime: --vars '{"only_run_chains": ["arbitrum"]}'
   Remove this gate once all chains are validated (same lifecycle as token_transfers). #}
{% macro native_transfers_enabled_chains() %}
  {{ return(['ethereum']) }}
{% endmacro %}

{# address_balances_enabled_chains() — REMOVED
   All 27 active chains enabled as of 2026-04-16 (PR #3795). Address balances now
   processes all chains in fact_evm_token_transfers by default.
   Use only_run_chains var to restrict at runtime: --vars '{"only_run_chains": ["tempo"]}'
#}


{# metrics_enabled_chains() — rollout gate for EVM metrics-mart cubes
   (parity_*, agg_daily_evm_token_*, agg_weekly_evm_token_*, agg_monthly_evm_token_*).

   Controls which chains the cubes process by default (when `only_run_chains`
   is not set). Starts restrictive at ['ethereum'] — the only chain where the
   parity comparison surface is currently validated and ratified — and expands
   as each additional chain ratifies through Phase 2/3 of the parity rollout.

   Override at runtime: --vars '{"only_run_chains": ["base"]}'
                       (runtime var wins; default applies only when var is empty).

   Same lifecycle as token_transfers_enabled_chains() and
   address_balances_enabled_chains() followed: start restrictive → expand list
   per ratification → remove macro once all chains are validated. The consumer
   pattern lives at the top of each gated cube — wraps the var-read with
   require_string_list + validate_chain_names so bare-string / mistyped --vars
   payloads fail loud at compile time (PR #4944):

       {%- set only_run_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
       {%- do validate_chain_names(only_run_chains, 'only_run_chains') -%}
       {%- if only_run_chains | length == 0 -%}
           {%- set only_run_chains = metrics_enabled_chains() -%}
       {%- endif -%}

   See `nextgen_dbt/CLAUDE.md` "Chain Configuration" for the consumer template
   and `apply_metrics_chain_presence_detection()` for the companion macro that
   auto-backfills history when a new chain joins the list. #}
{% macro metrics_enabled_chains() %}
  {{ return(['ethereum']) }}
{% endmacro %}

