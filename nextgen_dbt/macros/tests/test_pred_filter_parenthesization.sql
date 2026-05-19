{#
    Regression test for pred filter parenthesization (PR #3582).

    When pred filters contain OR clauses (from fully_backfill_chains or fully_backfill_events),
    the returned string MUST be wrapped in outer parentheses. Without them, dbt-snowflake's
    DELETE statement prepends AND, causing OR to escape the unique_key subquery scope due to
    SQL operator precedence (AND binds tighter than OR).

    See issue #3581 Finding 1 for full details.

    Usage:
        dbt run-operation test_pred_filter_parenthesization
#}

{% macro test_pred_filter_parenthesization() %}
    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("PRED FILTER PARENTHESIZATION TEST", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {# Test each pred filter macro with OR-producing inputs. Event backfills now
           flow through bridge-table SQL, not inline event dict args. #}
        {% set test_cases = [
            {
                'name': 'build_chain_date_pred_filter with backfill chains',
                'result': build_chain_date_pred_filter(3, ['ethereum'], [])
            },
            {
                'name': 'build_chain_event_date_pred_filter with detected-events bridge',
                'result': build_chain_event_date_pred_filter(3, [], [], detected_events_table='_unit_detected_events')
            },
            {
                'name': 'build_chain_contract_date_pred_filter with detected-events bridge',
                'result': build_chain_contract_date_pred_filter(3, [], [], [], detected_events_table='_unit_detected_events')
            }
        ] %}

        {% for tc in test_cases %}
            {% set has_or = ' OR ' in tc.result %}
            {% set is_wrapped = tc.result.strip().startswith('(') %}

            {% if has_or and not is_wrapped %}
                {{ log("  FAIL: " ~ tc.name, info=true) }}
                {{ log("    Output has OR but is NOT parenthesized", info=true) }}
                {{ log("    Got: " ~ tc.result, info=true) }}
                {% do results.append(false) %}
            {% elif has_or and is_wrapped %}
                {{ log("  PASS: " ~ tc.name ~ " (has OR, correctly wrapped)", info=true) }}
                {% do results.append(true) %}
            {% else %}
                {{ log("  PASS: " ~ tc.name ~ " (no OR clause, parens optional)", info=true) }}
                {% do results.append(true) %}
            {% endif %}
        {% endfor %}

        {{ log("", info=true) }}

        {% if false in results %}
            {{ log("FAILED: Pred filter parenthesization regression detected.", info=true) }}
            {{ log("OR clauses MUST be wrapped in parens to prevent SQL precedence issues.", info=true) }}
            {{ log("Fix: return('(' ~ base_pred ~ ')') in affected macros.", info=true) }}
            {{ exceptions.raise_compiler_error(
                "Pred filter parenthesization test failed. "
                ~ "OR clauses must be wrapped in outer parentheses to prevent "
                ~ "SQL operator precedence issues in dbt delete+insert DELETE statements. "
                ~ "See issue #3581 Finding 1."
            ) }}
        {% else %}
            {{ log("ALL TESTS PASSED (" ~ results | length ~ "/" ~ results | length ~ ")", info=true) }}
        {% endif %}
        {{ log("", info=true) }}
    {% endif %}

    {{ return("") }}
{% endmacro %}
