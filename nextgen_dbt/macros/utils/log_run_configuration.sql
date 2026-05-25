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
            - allow_full_refresh_evm_decoded_events: Dedicated lock for decoded_events (replaces evm_core)
            - allow_full_refresh_evm_token_transfers: Dedicated lock for token_transfers (replaces evm_core)
            - allow_full_refresh_evm_native_transfers: Dedicated lock for native_transfers
            - allow_full_refresh_coingecko: Dedicated lock for coingecko_token_prices + coingecko_token_contracts
            - allow_full_refresh_chains: Dedicated lock for chains_metadata silver/gold SCD2
            - allow_full_refresh_protocols: Dedicated lock for protocols + protocol_contracts silvers
            - allow_full_refresh_events_metadata: Dedicated lock for events_metadata bronze/silver
            - allow_full_refresh_address_labels: Dedicated lock for address_labels silver
            - allow_full_refresh_token_transfer_metrics: Dedicated lock for agg_daily_evm_token_transfer_metrics (metrics-mart Phase 1.1)
            - allow_full_refresh_token_address_metrics: Dedicated lock for agg_daily_evm_token_address_metrics (metrics-mart Phase 1.2)
            - allow_full_refresh_token_metrics_chain_token: Dedicated lock for agg_daily_evm_token_metrics_chain_token (metrics-mart Phase 1.3)
            - allow_full_refresh_token_metrics_chain: Dedicated lock for agg_daily_evm_token_metrics_chain (metrics-mart Phase 1.3)
            - allow_full_refresh_token_metrics_chain_transfer_type: Dedicated lock for agg_daily_evm_token_metrics_chain_transfer_type (metrics-mart Phase 1.3)
            - allow_full_refresh_token_metrics_symbol_transfer_type: Dedicated lock for agg_daily_evm_token_metrics_symbol_transfer_type (metrics-mart Phase 1.3)
            - allow_full_refresh_token_metrics_symbol: Dedicated lock for agg_daily_evm_token_metrics_symbol (metrics-mart Phase 1.3)
            - allow_full_refresh_weekly_token_transfer_metrics: Dedicated lock for agg_weekly_evm_token_transfer_metrics (metrics-mart Phase 1.9)
            - allow_full_refresh_weekly_token_metrics_chain_token: Dedicated lock for agg_weekly_evm_token_metrics_chain_token (metrics-mart Phase 1.9)
            - allow_full_refresh_weekly_token_metrics_chain: Dedicated lock for agg_weekly_evm_token_metrics_chain (metrics-mart Phase 1.9)
            - allow_full_refresh_weekly_token_metrics_chain_transfer_type: Dedicated lock for agg_weekly_evm_token_metrics_chain_transfer_type (metrics-mart Phase 1.9)
            - allow_full_refresh_weekly_token_metrics_symbol_transfer_type: Dedicated lock for agg_weekly_evm_token_metrics_symbol_transfer_type (metrics-mart Phase 1.9)
            - allow_full_refresh_weekly_token_metrics_symbol: Dedicated lock for agg_weekly_evm_token_metrics_symbol (metrics-mart Phase 1.9)
            - allow_full_refresh_monthly_token_transfer_metrics: Dedicated lock for agg_monthly_evm_token_transfer_metrics (metrics-mart Phase 1.9)
            - allow_full_refresh_monthly_token_metrics_chain_token: Dedicated lock for agg_monthly_evm_token_metrics_chain_token (metrics-mart Phase 1.9)
            - allow_full_refresh_monthly_token_metrics_chain: Dedicated lock for agg_monthly_evm_token_metrics_chain (metrics-mart Phase 1.9)
            - allow_full_refresh_monthly_token_metrics_chain_transfer_type: Dedicated lock for agg_monthly_evm_token_metrics_chain_transfer_type (metrics-mart Phase 1.9)
            - allow_full_refresh_monthly_token_metrics_symbol_transfer_type: Dedicated lock for agg_monthly_evm_token_metrics_symbol_transfer_type (metrics-mart Phase 1.9)
            - allow_full_refresh_monthly_token_metrics_symbol: Dedicated lock for agg_monthly_evm_token_metrics_symbol (metrics-mart Phase 1.9)
            - allow_full_refresh_token_metrics_by_entity: Dedicated lock for agg_daily_evm_token_metrics_by_entity (metrics-mart Phase 1.10)
            - allow_full_refresh_token_supply: Dedicated lock for agg_daily_evm_token_supply (metrics-mart Phase 2.2)
            - allow_full_refresh_token_fees: Dedicated lock for agg_daily_evm_token_fees (metrics-mart Phase 2.3)
            - allow_full_refresh_dimensions: Legacy catch-all — still gates legacy coingecko silver/gold headed for PR D/E deprecation. Do not add new models to this gate; use the per-subdomain var above.
            - enable_coingecko_correction_detection: Gate for the CoinGecko correction-detection bridge
            - fully_backfill_coingecko_ids: Force full history reload for specific coingecko_token_ids
            - enable_stablecoin_detection: Gate for the asset_class reclassification detection bridge (SVM stablecoin consumers + metrics-mart Phase 1.4 token_transfer_metrics cube)
            - fully_backfill_contracts: Force full history reload for specific contract_addresses (shared with token_transfers + stablecoin-detection consumers)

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
    {%- set allow_fr_registries = var('allow_full_refresh_registry', false) -%}
    {%- set allow_fr_observability = var('allow_full_refresh_observability', false) -%}
    {%- set allow_fr_chains = var('allow_full_refresh_chains', false) -%}
    {%- set allow_fr_protocols = var('allow_full_refresh_protocols', false) -%}
    {%- set allow_fr_events_metadata = var('allow_full_refresh_events_metadata', false) -%}
    {%- set allow_fr_address_labels = var('allow_full_refresh_address_labels', false) -%}
    {%- set allow_fr_evm_unified = var('allow_full_refresh_evm_unified', false) -%}
    {%- set allow_fr_evm_decoded_events = var('allow_full_refresh_evm_decoded_events', false) -%}
    {%- set allow_fr_evm_token_transfers = var('allow_full_refresh_evm_token_transfers', false) -%}
    {%- set allow_fr_evm_native_transfers = var('allow_full_refresh_evm_native_transfers', false) -%}
    {%- set allow_fr_coingecko = var('allow_full_refresh_coingecko', false) -%}
    {%- set allow_fr_token_transfer_metrics = var('allow_full_refresh_token_transfer_metrics', false) -%}
    {%- set allow_fr_token_address_metrics = var('allow_full_refresh_token_address_metrics', false) -%}
    {%- set allow_fr_token_metrics_chain_token = var('allow_full_refresh_token_metrics_chain_token', false) -%}
    {%- set allow_fr_token_metrics_chain = var('allow_full_refresh_token_metrics_chain', false) -%}
    {%- set allow_fr_token_metrics_chain_transfer_type = var('allow_full_refresh_token_metrics_chain_transfer_type', false) -%}
    {%- set allow_fr_token_metrics_symbol_transfer_type = var('allow_full_refresh_token_metrics_symbol_transfer_type', false) -%}
    {%- set allow_fr_token_metrics_symbol = var('allow_full_refresh_token_metrics_symbol', false) -%}
    {%- set allow_fr_weekly_token_transfer_metrics = var('allow_full_refresh_weekly_token_transfer_metrics', false) -%}
    {%- set allow_fr_weekly_token_metrics_chain_token = var('allow_full_refresh_weekly_token_metrics_chain_token', false) -%}
    {%- set allow_fr_weekly_token_metrics_chain = var('allow_full_refresh_weekly_token_metrics_chain', false) -%}
    {%- set allow_fr_weekly_token_metrics_chain_transfer_type = var('allow_full_refresh_weekly_token_metrics_chain_transfer_type', false) -%}
    {%- set allow_fr_weekly_token_metrics_symbol_transfer_type = var('allow_full_refresh_weekly_token_metrics_symbol_transfer_type', false) -%}
    {%- set allow_fr_weekly_token_metrics_symbol = var('allow_full_refresh_weekly_token_metrics_symbol', false) -%}
    {%- set allow_fr_monthly_token_transfer_metrics = var('allow_full_refresh_monthly_token_transfer_metrics', false) -%}
    {%- set allow_fr_monthly_token_metrics_chain_token = var('allow_full_refresh_monthly_token_metrics_chain_token', false) -%}
    {%- set allow_fr_monthly_token_metrics_chain = var('allow_full_refresh_monthly_token_metrics_chain', false) -%}
    {%- set allow_fr_monthly_token_metrics_chain_transfer_type = var('allow_full_refresh_monthly_token_metrics_chain_transfer_type', false) -%}
    {%- set allow_fr_monthly_token_metrics_symbol_transfer_type = var('allow_full_refresh_monthly_token_metrics_symbol_transfer_type', false) -%}
    {%- set allow_fr_monthly_token_metrics_symbol = var('allow_full_refresh_monthly_token_metrics_symbol', false) -%}
    {%- set allow_fr_token_metrics_by_entity = var('allow_full_refresh_token_metrics_by_entity', false) -%}
    {%- set allow_fr_token_supply = var('allow_full_refresh_token_supply', false) -%}
    {%- set allow_fr_token_fees = var('allow_full_refresh_token_fees', false) -%}

    {#- CoinGecko rebuild vars -#}
    {%- set enable_cg_correction_detection = var('enable_coingecko_correction_detection', false) -%}
    {%- set backfill_coingecko_ids = require_string_list(var('fully_backfill_coingecko_ids', []), 'fully_backfill_coingecko_ids') -%}

    {#- Stablecoin detection vars (SVM consumers + metrics-mart Phase 1.4 token_transfer_metrics cube) -#}
    {%- set enable_stablecoin_detection = var('enable_stablecoin_detection', false) -%}
    {%- set backfill_contracts = require_string_list(var('fully_backfill_contracts', []), 'fully_backfill_contracts') -%}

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
    {#- Chain/event-level override vars (require_string_list raises loud on bare-string misuse). -#}
    {%- set backfill_chains = require_string_list(var('fully_backfill_chains', []), 'fully_backfill_chains') -%}
    {%- set backfill_events = var('fully_backfill_events', []) -%}
    {%- set only_chains = require_string_list(var('only_run_chains', []), 'only_run_chains') -%}
    {%- do validate_chain_names(backfill_chains, 'fully_backfill_chains') -%}
    {%- do validate_chain_names(only_chains, 'only_run_chains') -%}

    {{ log("------------------------------------------------------------", info=true) }}
    {{ log("  Effective lookback: " ~ effective_lookback, info=true) }}
    {{ log("  fully_backfill_chains: " ~ (backfill_chains|join(", ") if backfill_chains|length > 0 else "not set"), info=true) }}
    {{ log("  fully_backfill_events: " ~ (backfill_events|join(", ") if backfill_events|length > 0 else "not set"), info=true) }}
    {{ log("  only_run_chains:       " ~ (only_chains|join(", ") if only_chains|length > 0 else "not set (all enabled chains)"), info=true) }}
    {{ log("  fully_backfill_coingecko_ids:        " ~ (backfill_coingecko_ids|join(", ") if backfill_coingecko_ids|length > 0 else "not set"), info=true) }}
    {{ log("  enable_coingecko_correction_detection: " ~ enable_cg_correction_detection, info=true) }}
    {{ log("  enable_stablecoin_detection:         " ~ enable_stablecoin_detection, info=true) }}
    {{ log("  fully_backfill_contracts:            " ~ (backfill_contracts|join(", ") if backfill_contracts|length > 0 else "not set"), info=true) }}

    {#- EVM chain summary: compute active chains per fact type from config -#}
    {%- set evm_chains = evm_chains_config() -%}
    {%- set fact_types = ['blocks', 'events', 'traces', 'transactions'] -%}
    {%- set only_chains_lower = only_chains | map('lower') | list -%}
    {%- if evm_chains|length > 0 -%}
        {{ log("------------------------------------------------------------", info=true) }}
        {{ log("EVM CHAIN SUMMARY", info=true) }}
        {%- for ft in fact_types -%}
            {%- set ft_chains = [] -%}
            {%- for chain in evm_chains -%}
                {%- if ft in chain.get('enabled_facts', []) -%}
                    {%- do ft_chains.append(chain.name) -%}
                {%- endif -%}
            {%- endfor -%}
            {%- set ft_chains_lower = ft_chains | map('lower') | list -%}
            {%- set pad = " " * (13 - ft|length) -%}
            {%- if only_chains_lower|length > 0 -%}
                {%- set filtered = [] -%}
                {%- set not_enabled = [] -%}
                {%- for name in only_chains_lower -%}
                    {%- if name in ft_chains_lower -%}
                        {%- do filtered.append(name) -%}
                    {%- else -%}
                        {%- do not_enabled.append(name) -%}
                    {%- endif -%}
                {%- endfor -%}
                {%- if filtered|length > 0 -%}
                    {{ log("  " ~ ft ~ ":" ~ pad ~ filtered|length ~ " chains (" ~ filtered|join(", ") ~ ")", info=true) }}
                    {%- if not_enabled|length > 0 -%}
                        {{ log("    WARNING: " ~ not_enabled|join(", ") ~ " not enabled for " ~ ft, info=true) }}
                    {%- endif -%}
                {%- else -%}
                    {{ log("  " ~ ft ~ ":" ~ pad ~ "0 chains — skipped (" ~ not_enabled|join(", ") ~ " not enabled for " ~ ft ~ ")", info=true) }}
                {%- endif -%}
            {%- else -%}
                {{ log("  " ~ ft ~ ":" ~ pad ~ ft_chains|length ~ " chains", info=true) }}
            {%- endif -%}
        {%- endfor -%}
    {%- endif -%}

    {#- Only show protection status if full_refresh is active -#}
    {%- if full_refresh_flag -%}
        {{ log("------------------------------------------------------------", info=true) }}
        {{ log("  FULL REFRESH PROTECTION STATUS:", info=true) }}
        {{ log("    allow_full_refresh_dimensions (legacy):  " ~ allow_fr_dimensions ~ (" (UNLOCKED)" if allow_fr_dimensions else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_registry:             " ~ allow_fr_registries ~ (" (UNLOCKED)" if allow_fr_registries else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_observability:        " ~ allow_fr_observability ~ (" (UNLOCKED)" if allow_fr_observability else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_chains:               " ~ allow_fr_chains ~ (" (UNLOCKED)" if allow_fr_chains else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_protocols:            " ~ allow_fr_protocols ~ (" (UNLOCKED)" if allow_fr_protocols else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_events_metadata:      " ~ allow_fr_events_metadata ~ (" (UNLOCKED)" if allow_fr_events_metadata else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_address_labels:       " ~ allow_fr_address_labels ~ (" (UNLOCKED)" if allow_fr_address_labels else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_evm_unified:          " ~ allow_fr_evm_unified ~ (" (UNLOCKED)" if allow_fr_evm_unified else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_evm_decoded_events:   " ~ allow_fr_evm_decoded_events ~ (" (UNLOCKED)" if allow_fr_evm_decoded_events else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_evm_token_transfers:  " ~ allow_fr_evm_token_transfers ~ (" (UNLOCKED)" if allow_fr_evm_token_transfers else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_evm_native_transfers: " ~ allow_fr_evm_native_transfers ~ (" (UNLOCKED)" if allow_fr_evm_native_transfers else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_coingecko:            " ~ allow_fr_coingecko ~ (" (UNLOCKED)" if allow_fr_coingecko else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_transfer_metrics: " ~ allow_fr_token_transfer_metrics ~ (" (UNLOCKED)" if allow_fr_token_transfer_metrics else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_address_metrics:  " ~ allow_fr_token_address_metrics ~ (" (UNLOCKED)" if allow_fr_token_address_metrics else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_metrics_chain_token:          " ~ allow_fr_token_metrics_chain_token ~ (" (UNLOCKED)" if allow_fr_token_metrics_chain_token else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_metrics_chain:                " ~ allow_fr_token_metrics_chain ~ (" (UNLOCKED)" if allow_fr_token_metrics_chain else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_metrics_chain_transfer_type:  " ~ allow_fr_token_metrics_chain_transfer_type ~ (" (UNLOCKED)" if allow_fr_token_metrics_chain_transfer_type else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_metrics_symbol_transfer_type: " ~ allow_fr_token_metrics_symbol_transfer_type ~ (" (UNLOCKED)" if allow_fr_token_metrics_symbol_transfer_type else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_metrics_symbol:               " ~ allow_fr_token_metrics_symbol ~ (" (UNLOCKED)" if allow_fr_token_metrics_symbol else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_weekly_token_transfer_metrics:                " ~ allow_fr_weekly_token_transfer_metrics ~ (" (UNLOCKED)" if allow_fr_weekly_token_transfer_metrics else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_weekly_token_metrics_chain_token:             " ~ allow_fr_weekly_token_metrics_chain_token ~ (" (UNLOCKED)" if allow_fr_weekly_token_metrics_chain_token else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_weekly_token_metrics_chain:                   " ~ allow_fr_weekly_token_metrics_chain ~ (" (UNLOCKED)" if allow_fr_weekly_token_metrics_chain else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_weekly_token_metrics_chain_transfer_type:     " ~ allow_fr_weekly_token_metrics_chain_transfer_type ~ (" (UNLOCKED)" if allow_fr_weekly_token_metrics_chain_transfer_type else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_weekly_token_metrics_symbol_transfer_type:    " ~ allow_fr_weekly_token_metrics_symbol_transfer_type ~ (" (UNLOCKED)" if allow_fr_weekly_token_metrics_symbol_transfer_type else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_weekly_token_metrics_symbol:                  " ~ allow_fr_weekly_token_metrics_symbol ~ (" (UNLOCKED)" if allow_fr_weekly_token_metrics_symbol else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_monthly_token_transfer_metrics:               " ~ allow_fr_monthly_token_transfer_metrics ~ (" (UNLOCKED)" if allow_fr_monthly_token_transfer_metrics else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_monthly_token_metrics_chain_token:            " ~ allow_fr_monthly_token_metrics_chain_token ~ (" (UNLOCKED)" if allow_fr_monthly_token_metrics_chain_token else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_monthly_token_metrics_chain:                  " ~ allow_fr_monthly_token_metrics_chain ~ (" (UNLOCKED)" if allow_fr_monthly_token_metrics_chain else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_monthly_token_metrics_chain_transfer_type:    " ~ allow_fr_monthly_token_metrics_chain_transfer_type ~ (" (UNLOCKED)" if allow_fr_monthly_token_metrics_chain_transfer_type else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_monthly_token_metrics_symbol_transfer_type:   " ~ allow_fr_monthly_token_metrics_symbol_transfer_type ~ (" (UNLOCKED)" if allow_fr_monthly_token_metrics_symbol_transfer_type else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_monthly_token_metrics_symbol:                 " ~ allow_fr_monthly_token_metrics_symbol ~ (" (UNLOCKED)" if allow_fr_monthly_token_metrics_symbol else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_metrics_by_entity:                      " ~ allow_fr_token_metrics_by_entity ~ (" (UNLOCKED)" if allow_fr_token_metrics_by_entity else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_supply:                                 " ~ allow_fr_token_supply ~ (" (UNLOCKED)" if allow_fr_token_supply else " (protected)"), info=true) }}
        {{ log("    allow_full_refresh_token_fees:                                   " ~ allow_fr_token_fees ~ (" (UNLOCKED)" if allow_fr_token_fees else " (protected)"), info=true) }}
    {%- endif -%}

    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}

{% endmacro %}
