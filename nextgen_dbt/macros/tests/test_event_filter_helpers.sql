{% macro test_event_filter_helpers() %}
    {#-
        Unit tests for event identifier formatting and the current bridge-table
        event/contract incremental filter paths.

        Usage:
            dbt run-operation test_event_filter_helpers --target dev
    -#}

    {% if execute %}
        {% set results = [] %}
        {% set events = [
            {'topic_zero': '0xaaa', 'itc': 2},
            {'topic_zero': '0xbbb', 'itc': 3}
        ] %}

        {% set empty_sql = format_event_identifier_filter([], 'topic_0') | trim %}
        {% set empty_passed = empty_sql == '1=0' %}
        {% do results.append({'test': 'empty_event_list_false_clause', 'passed': empty_passed}) %}

        {% set tuple_sql = format_event_identifier_filter(events, 'e.topic_0', itc_expression='array_size(e.topics) - 1') %}
        {% set tuple_passed = "(e.topic_0, array_size(e.topics) - 1) IN" in tuple_sql
            and "('0xaaa', 2)" in tuple_sql
            and "('0xbbb', 3)" in tuple_sql %}
        {% do results.append({'test': 'tuple_identifier_clause', 'passed': tuple_passed}) %}

        {% set artemis_id_sql = format_event_identifier_filter(
            events,
            'topic_0',
            artemis_event_id_column='dbt_internal_dest.artemis_event_id'
        ) %}
        {% set artemis_id_passed = "dbt_internal_dest.artemis_event_id IN" in artemis_id_sql
            and "SELECT md5(column1 || '-' || column2::varchar)" in artemis_id_sql
            and "('0xaaa', 2)" in artemis_id_sql
            and "('0xbbb', 3)" in artemis_id_sql %}
        {% do results.append({'test': 'artemis_event_id_clause', 'passed': artemis_id_passed}) %}

        {% set flat_sql = format_event_identifier_filter(events, 'e.topic_0') %}
        {% set flat_passed = "e.topic_0 IN" in flat_sql
            and "'0xaaa'" in flat_sql
            and "'0xbbb'" in flat_sql %}
        {% do results.append({'test': 'flat_topic_clause', 'passed': flat_passed}) %}

        {% set event_pred = build_chain_event_date_pred_filter(
            3,
            fully_backfill_chains=['Ethereum'],
            only_run_chains=['Base'],
            detected_events_table='_unit_detected_events'
        ) %}
        {% set event_pred_passed = "dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)" in event_pred
            and "dbt_internal_dest.chain IN ('ethereum')" in event_pred
            and "(dbt_internal_dest.topic_0, dbt_internal_dest.indexed_topic_count) IN (SELECT topic_zero, indexed_topic_count FROM _unit_detected_events)" in event_pred
            and event_pred.endswith("AND dbt_internal_dest.chain IN ('base')") %}
        {% do results.append({'test': 'event_pred_bridge_and_chain_scope', 'passed': event_pred_passed}) %}

        {% set event_cte = build_chain_event_date_cte_filter(
            3,
            fully_backfill_chains=['Ethereum'],
            table_alias='e',
            only_run_chains=['Base'],
            detected_events_table='_unit_detected_events'
        ) %}
        {% set event_cte_passed = "e.block_date >= dateadd(day, -3, sysdate()::date)" in event_cte
            and "OR (e.topic_0, e.indexed_topic_count) IN" in event_cte
            and "SELECT topic_zero, indexed_topic_count FROM _unit_detected_events" in event_cte
            and "AND e.chain IN ('base')" in event_cte %}
        {% do results.append({'test': 'event_cte_bridge_and_chain_scope', 'passed': event_cte_passed}) %}

        {% set contract_pred = build_chain_contract_date_pred_filter(
            3,
            fully_backfill_chains=['Ethereum'],
            fully_backfill_contracts=['0xABC'],
            only_run_chains=['Base'],
            detected_events_table='_unit_detected_events'
        ) %}
        {% set contract_pred_passed = "dbt_internal_dest.block_date >= dateadd(day, -4, sysdate()::date)" in contract_pred
            and "dbt_internal_dest.artemis_event_id IN (SELECT md5(topic_zero || '-' || indexed_topic_count::varchar) FROM _unit_detected_events)" in contract_pred
            and "dbt_internal_dest.contract_address IN ('0xabc')" in contract_pred
            and contract_pred.endswith("AND dbt_internal_dest.chain IN ('base')") %}
        {% do results.append({'test': 'contract_pred_event_and_contract_scope', 'passed': contract_pred_passed}) %}

        {% set contract_cte = build_chain_contract_date_cte_filter(
            3,
            fully_backfill_chains=['Ethereum'],
            fully_backfill_contracts=['0xABC'],
            table_alias='c',
            only_run_chains=['Base'],
            detected_events_table='_unit_detected_events'
        ) %}
        {% set contract_cte_passed = "c.block_date >= dateadd(day, -3, sysdate()::date)" in contract_cte
            and "OR (c.topic_0, c.indexed_topic_count) IN" in contract_cte
            and "OR c.contract_address IN ('0xabc')" in contract_cte
            and "AND c.chain IN ('base')" in contract_cte %}
        {% do results.append({'test': 'contract_cte_event_and_contract_scope', 'passed': contract_cte_passed}) %}

        {% set passed_count = results | selectattr('passed', 'equalto', true) | list | length %}
        {% set total_count = results | length %}

        {% for result in results %}
            {{ log(("PASS " if result.passed else "FAIL ") ~ result.test, info=true) }}
        {% endfor %}

        {% if passed_count != total_count %}
            {{ exceptions.raise_compiler_error(
                "test_event_filter_helpers: " ~ (total_count - passed_count) ~ " of "
                ~ total_count ~ " test case(s) failed"
            ) }}
        {% endif %}
    {% endif %}

    {{ return("") }}
{% endmacro %}
