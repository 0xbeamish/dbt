{% macro test_event_metadata_output_hash_not_exists() %}
    {#-
        Substring assertions on `event_metadata_output_hash_not_exists` emitted SQL.

        Four cases against the two parameterizations used in production:

          DE  = (synced_through, ['event_name', 'event_info::varchar'])
          TT  = (synced_through, ['event_name', 'event_subtype'], event_category='token_transfer')

          1. TT injects `AND prev.event_category = 'token_transfer'`
          2. DE omits any `event_category` predicate
          3. TT MD5 includes `event_subtype` and excludes `event_info`
          4. DE MD5 includes `event_info` and excludes `event_subtype`

        Not picked up by `dbt test` — run manually:
            dbt run-operation test_event_metadata_output_hash_not_exists --target dev

        Raises compiler error if any assertion fails.
    -#}

    {% if execute %}
        {{ log("", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("test_event_metadata_output_hash_not_exists — 4 assertions", info=true) }}
        {{ log("=" * 80, info=true) }}
        {{ log("", info=true) }}

        {% set results = [] %}

        {% set de_sql = event_metadata_output_hash_not_exists('2026-01-01', ['event_name', 'event_info::varchar']) | trim %}
        {% set tt_sql = event_metadata_output_hash_not_exists('2026-01-01', ['event_name', 'event_subtype'], event_category='token_transfer') | trim %}

        {# 1. TT injects event_category predicate #}
        {% set t1 = ("event_category = 'token_transfer'" in tt_sql) %}
        {{ log("TEST 1: TT injects event_category predicate — " ~ ("PASS" if t1 else "FAIL"), info=true) }}
        {% do results.append({"test": "tt_event_category_predicate_present", "passed": t1}) %}

        {# 2. DE omits event_category predicate #}
        {% set t2 = ("event_category" not in de_sql) %}
        {{ log("TEST 2: DE omits event_category predicate — " ~ ("PASS" if t2 else "FAIL"), info=true) }}
        {% do results.append({"test": "de_event_category_predicate_absent", "passed": t2}) %}

        {# 3. TT MD5 has event_subtype, not event_info #}
        {% set t3 = ("event_subtype" in tt_sql) and ("event_info" not in tt_sql) %}
        {{ log("TEST 3: TT MD5 column set (event_subtype present, event_info absent) — " ~ ("PASS" if t3 else "FAIL"), info=true) }}
        {% do results.append({"test": "tt_md5_column_set", "passed": t3}) %}

        {# 4. DE MD5 has event_info, not event_subtype #}
        {% set t4 = ("event_info" in de_sql) and ("event_subtype" not in de_sql) %}
        {{ log("TEST 4: DE MD5 column set (event_info present, event_subtype absent) — " ~ ("PASS" if t4 else "FAIL"), info=true) }}
        {% do results.append({"test": "de_md5_column_set", "passed": t4}) %}

        {{ log("", info=true) }}
        {% set passed_count = results | selectattr("passed", "equalto", true) | list | length %}
        {% set total_count = results | length %}

        {% if passed_count == total_count %}
            {{ log("ALL TESTS PASSED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
        {% else %}
            {{ exceptions.raise_compiler_error(
                "test_event_metadata_output_hash_not_exists: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " assertion(s) failed — see log above"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
