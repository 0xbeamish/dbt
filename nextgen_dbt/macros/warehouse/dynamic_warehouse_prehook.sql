{#
  Dynamic Warehouse Selection Pre-hook
  
  Switches warehouse based on run mode:
  - test_mode=true: Always SMALL (overrides everything - limited data)
  - full-refresh (without test_mode): LARGE warehouse
  - Normal incremental: SMALL warehouse
  
  Usage in model config:
    {{ config(
        pre_hook=[dynamic_warehouse_prehook('MY_SMALL_WH', 'MY_XL_WH')],
        ...
    ) }}
  
  Note: We can only reliably check flags and vars at compile time.
  Table existence checks don't work because `this` and `config` aren't 
  resolved during manifest compilation when pre-hook SQL is generated.
  
  Workflow:
  - Test mode (any): dbt run --vars '{"test_mode": true}' → SMALL
  - Test mode + full refresh: dbt run --full-refresh --vars '{"test_mode": true}' → SMALL
  - Full refresh: dbt run --full-refresh → XL
  - Daily incremental: dbt run → SMALL
#}

{% macro dynamic_warehouse_prehook(small_warehouse, large_warehouse) %}
{%- if var('test_mode', false) %}
USE WAREHOUSE {{ small_warehouse }}
{%- elif flags.FULL_REFRESH %}
USE WAREHOUSE {{ large_warehouse }}
{%- else %}
USE WAREHOUSE {{ small_warehouse }}
{%- endif %}
{% endmacro %}
