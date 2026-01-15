{#
  Dynamic Warehouse Selection Pre-hook
  
  Switches warehouse based on --full-refresh flag:
  - Normal run (incremental): Uses small warehouse  
  - Full refresh (--full-refresh): Uses large warehouse
  
  Usage in model config:
    {{ config(
        pre_hook=[dynamic_warehouse_prehook('MY_SMALL_WH', 'MY_XL_WH')],
        ...
    ) }}
  
  Note: We can only reliably check flags.FULL_REFRESH at compile time.
  Table existence checks don't work because `this` and `config` aren't 
  resolved during manifest compilation when pre-hook SQL is generated.
  
  Workflow:
  - Initial load: dbt run --full-refresh → XL warehouse
  - Daily incremental: dbt run → SMALL warehouse  
  - Rebuild: dbt run --full-refresh → XL warehouse
#}

{% macro dynamic_warehouse_prehook(small_warehouse, large_warehouse) %}
{%- if flags.FULL_REFRESH %}
USE WAREHOUSE {{ large_warehouse }}
{%- else %}
USE WAREHOUSE {{ small_warehouse }}
{%- endif %}
{% endmacro %}
