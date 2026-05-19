{% macro test_provider_hash_helpers() %}
    {#-
        Unit tests for small provider/hash SQL generator macros that are used
        broadly but previously had no run-operation coverage.

        Usage:
            dbt run-operation test_provider_hash_helpers --target dev
    -#}

    {% if execute %}
        {% set results = [] %}

        {% set goldsky_default = goldsky_hex_to_number('raw_value') %}
        {% set goldsky_default_passed = "coalesce(" in goldsky_default
            and "try_to_number(" in goldsky_default
            and "repeat('X'" in goldsky_default
            and "try_cast(trim(raw_value) as number)" in goldsky_default
            and "0" in goldsky_default %}
        {% do results.append({'test': 'goldsky_hex_to_number_default_coalesce', 'passed': goldsky_default_passed}) %}

        {% set goldsky_nullable = goldsky_hex_to_number('raw_value', default_value=none) %}
        {% set goldsky_nullable_passed = "coalesce(" not in goldsky_nullable
            and "try_to_number(" in goldsky_nullable
            and "try_cast(trim(raw_value) as number)" in goldsky_nullable %}
        {% do results.append({'test': 'goldsky_hex_to_number_nullable', 'passed': goldsky_nullable_passed}) %}

        {% set hash_sql = normalize_numeric_for_hash('p.price', precision=9) %}
        {% set hash_passed = "coalesce(" in hash_sql
            and "round(p.price::number(38, 9), 9)::varchar" in hash_sql
            and "''" in hash_sql %}
        {% do results.append({'test': 'normalize_numeric_for_hash_precision', 'passed': hash_passed}) %}

        {% set status_sql = get_tx_success_status('tx.receipt_status') %}
        {% set status_passed = "when tx.receipt_status = '1' then true" in status_sql
            and "when tx.receipt_status = '0' then false" in status_sql
            and "else null" in status_sql
            and "end::boolean" in status_sql %}
        {% do results.append({'test': 'get_tx_success_status_shape', 'passed': status_passed}) %}

        {% set passed_count = results | selectattr('passed', 'equalto', true) | list | length %}
        {% set total_count = results | length %}

        {% for result in results %}
            {{ log(("PASS " if result.passed else "FAIL ") ~ result.test, info=true) }}
        {% endfor %}

        {% if passed_count != total_count %}
            {{ exceptions.raise_compiler_error(
                "test_provider_hash_helpers: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
