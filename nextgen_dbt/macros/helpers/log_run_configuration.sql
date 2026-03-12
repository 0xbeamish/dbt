{% macro log_run_configuration() %}
    {#-
        Logs the run configuration once at the start of a dbt run.

        This provides a single summary of key configuration variables instead of
        logging from every model during compilation.

        Called via on-run-start hook in dbt_project.yml.

        Configuration vars logged:
            - test_mode: Whether running in test/dev mode (1-day lookback)
            - lookback_days: Explicit lookback override (if set)
            - full_refresh: Whether --full-refresh flag is set
            - debug_logging: Whether verbose per-model logging is enabled
            - override_warehouse: Force a specific warehouse for all models
            - decode_udf_version: UDF version used in decoded_events hash computation
            - fully_backfill_chains: Force full history load for specific chains
            - fully_backfill_events: Force full history load for specific event topic_0s
            - only_run_chains: Restrict run to specific chains only
            - allow_full_refresh_*: Protection overrides for critical tables

        Usage:
            # In dbt_project.yml:
            on-run-start:
              - "{{ log_run_configuration() }}"

            # Then run normally - you'll see one summary at the start:
            dbt run --select my_model --vars '{"test_mode": true}'
    -#}

    {%- set test_mode = var('test_mode', false) -%}
    {%- set explicit_lookback = var('lookback_days', none) -%}
    {%- set debug_logging = var('debug_logging', false) -%}
    {%- set override_wh = var('override_warehouse', none) -%}
    {%- set full_refresh_flag = flags.FULL_REFRESH -%}

    {#- Full refresh protection vars -#}
    {%- set allow_fr_dimensions = var('allow_full_refresh_dimensions', false) -%}
    {%- set allow_fr_registries = var('allow_full_refresh_registries', false) -%}
    {%- set allow_fr_observability = var('allow_full_refresh_observability', false) -%}
    {%- set allow_fr_chains = var('allow_full_refresh_chains', false) -%}
    {%- set allow_fr_evm_unified = var('allow_full_refresh_evm_unified', false) -%}

    {#- Determine effective lookback for display -#}
    {%- if explicit_lookback is not none -%}
        {%- set effective_lookback = explicit_lookback ~ " days (explicit)" -%}
    {%- elif test_mode -%}
        {%- set effective_lookback = "1 day (test_mode)" -%}
    {%- elif full_refresh_flag -%}
        {%- set effective_lookback = "all data (full_refresh)" -%}
    {%- else -%}
        {%- set effective_lookback = "3 days (default)" -%}
    {%- endif -%}

    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("DBT RUN CONFIGURATION", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("  test_mode:      " ~ test_mode, info=true) }}
    {{ log("  lookback_days:  " ~ (explicit_lookback if explicit_lookback is not none else "not set"), info=true) }}
    {{ log("  full_refresh:   " ~ full_refresh_flag, info=true) }}
    {{ log("  debug_logging:  " ~ debug_logging, info=true) }}
    {{ log("  override_warehouse: " ~ (override_wh if override_wh is not none else "not set"), info=true) }}
    {%- set udf_version = var('decode_udf_version', 'v5.0') %}
    {{ log("  decode_udf_version: " ~ udf_version, info=true) }}
    {#- Chain/event-level override vars -#}
    {%- set backfill_chains = var('fully_backfill_chains', []) -%}
    {%- set backfill_events = var('fully_backfill_events', []) -%}
    {%- set only_chains = var('only_run_chains', []) -%}

    {{ log("------------------------------------------------------------", info=true) }}
    {{ log("  Effective lookback: " ~ effective_lookback, info=true) }}
    {{ log("  fully_backfill_chains: " ~ (backfill_chains|join(", ") if backfill_chains|length > 0 else "not set"), info=true) }}
    {{ log("  fully_backfill_events: " ~ (backfill_events|join(", ") if backfill_events|length > 0 else "not set"), info=true) }}
    {{ log("  only_run_chains:       " ~ (only_chains|join(", ") if only_chains|length > 0 else "not set (all enabled chains)"), info=true) }}

    {#- Only show protection status if full_refresh is active -#}
    {%- if full_refresh_flag -%}
        {{ log("------------------------------------------------------------", info=true) }}
        {{ log("  FULL REFRESH PROTECTION STATUS:", info=true) }}
        {{ log("    allow_full_refresh_dimensions:    " ~ allow_fr_dimensions ~ (" (UNLOCKED)" if allow_fr_dimensions else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_registries:    " ~ allow_fr_registries ~ (" (UNLOCKED)" if allow_fr_registries else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_observability: " ~ allow_fr_observability ~ (" (UNLOCKED)" if allow_fr_observability else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_chains:        " ~ allow_fr_chains ~ (" (UNLOCKED)" if allow_fr_chains else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_evm_unified:   " ~ allow_fr_evm_unified ~ (" (UNLOCKED)" if allow_fr_evm_unified else " (protected)"), info=true) }}
    {%- endif -%}

    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}

{% endmacro %}
