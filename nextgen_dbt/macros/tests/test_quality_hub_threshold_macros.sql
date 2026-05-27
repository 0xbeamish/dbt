{% macro test_quality_hub_threshold_macros() %}
    {#-
        Unit tests for validation-threshold macro expansion from the
        validation_thresholds var tree.

        Usage:
            dbt run-operation test_quality_hub_threshold_macros --target dev
    -#}

    {% if execute %}
        {% set results = [] %}

        {% set token_symbol_fail = read_validation_threshold(
            'migration_validation',
            'null_rate.token_symbol',
            'fail_above'
        ) %}
        {% do results.append({
            'test': 'read_validation_threshold_scalar_leaf',
            'passed': token_symbol_fail == 0.01
        }) %}

        {% set comparison_case = build_threshold_case_expr(
            'comparison',
            'metrics',
            'warn_relative',
            'metric_name'
        ) %}
        {% set comparison_case_passed = "CASE metric_name" in comparison_case
            and "WHEN 'stablecoin_transfer_volume_all' THEN 0.001" in comparison_case
            and "WHEN 'stablecoin_dau' THEN 0.01" in comparison_case
            and "WHEN 'stablecoin_supply' THEN 0.0005" in comparison_case %}
        {% do results.append({'test': 'build_threshold_case_expr_metric_dispatch', 'passed': comparison_case_passed}) %}

        {% set string_case = build_threshold_case_expr(
            'comparison',
            'metrics',
            'direction',
            'threshold_key'
        ) %}
        {% set string_case_passed = "CASE threshold_key" in string_case
            and "WHEN 'stablecoin_supply' THEN 'bidirectional'" in string_case %}
        {% do results.append({'test': 'build_threshold_case_expr_quotes_string_dispatch', 'passed': string_case_passed}) %}

        {% set passed_count = results | selectattr('passed', 'equalto', true) | list | length %}
        {% set total_count = results | length %}

        {% for result in results %}
            {{ log(("PASS " if result.passed else "FAIL ") ~ result.test, info=true) }}
        {% endfor %}

        {% if passed_count != total_count %}
            {{ exceptions.raise_compiler_error(
                "test_quality_hub_threshold_macros: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
