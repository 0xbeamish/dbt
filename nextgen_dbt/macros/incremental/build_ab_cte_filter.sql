{#
    CTE filter for address_balances — references bridge table.

    Purpose-built for the address_balances pipeline. References the
    _ab_backfill_targets bridge table (created by create_backfill_targets_bridge)
    for all backfill scopes: chains, contracts, addresses.

    IMPORTANT: This filter is applied to fact_evm_token_transfers (the SOURCE),
    where the address is split across from_address and to_address columns.
    Address backfill must match BOTH columns to capture all transfers involving
    the target address.

    Paired with build_ab_pred_filter (target-side predicate).
    Both reference the same bridge table — single source of truth.

    Usage:
        WHERE {{ build_ab_cte_filter(
            lookback_days,
            only_run_chains=only_run_chains,
            backfill_targets_table='_ab_backfill_targets'
        ) }}
#}

{% macro build_ab_cte_filter(
    lookback_days,
    date_column='block_date',
    table_alias=none,
    only_run_chains=[],
    backfill_targets_table=none
) %}
    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') -%}

    {%- set prefix = table_alias ~ "." if table_alias else "" -%}

    {%- if this is defined -%}
        {%- set in_incremental_mode = is_incremental() -%}
    {%- else -%}
        {%- set in_incremental_mode = lookback_days is not none -%}
    {%- endif -%}

    {%- if not in_incremental_mode or lookback_days is none -%}
    {%- if only_run_chains | length > 0 -%}
    {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
    {%- else -%}
    1=1
    {%- endif -%}
    {%- else -%}

        {%- set has_bridge = backfill_targets_table is not none -%}
        {#- Always wrap the OR-clause group in outer parens so callers can safely
            append additional AND clauses (e.g. `WHERE {{ macro }} AND amount_raw IS NOT NULL`).
            Without these outer parens, `A OR B OR C AND D` parses as `A OR B OR (C AND D)`
            per SQL operator precedence — any caller-side AND filter would silently apply
            only to the last OR branch and let unfiltered rows through every other branch.
            Surfaced 2026-05-24 via persistent NULL accumulation in fact_evm_address_balances
            despite #5029's `AND amount_raw IS NOT NULL` filter (which was parsing as
            `OR (to_address IN backfill AND amount_raw IS NOT NULL)` — ineffective on the
            primary date-lookback branch). Outer parens here make the macro's emit
            self-contained for caller composition. -#}
    (
    (
        {{ prefix }}{{ date_column }} >= dateadd(day, -{{ lookback_days }}, sysdate()::date)
    )
        {%- if has_bridge %}
    OR {{ prefix }}chain IN (SELECT backfill_value FROM {{ backfill_targets_table }} WHERE backfill_type = 'chain')
    OR {{ prefix }}contract_address IN (SELECT backfill_value FROM {{ backfill_targets_table }} WHERE backfill_type = 'contract')
    OR {{ prefix }}from_address IN (SELECT backfill_value FROM {{ backfill_targets_table }} WHERE backfill_type = 'address')
    OR {{ prefix }}to_address IN (SELECT backfill_value FROM {{ backfill_targets_table }} WHERE backfill_type = 'address')
        {%- endif %}
    )
        {%- if only_run_chains | length > 0 %}
    AND {{ prefix }}chain IN ({{ "'" ~ (only_run_chains | map('lower') | list | join("', '")) ~ "'" }})
        {%- endif %}
    {%- endif -%}
{% endmacro %}
