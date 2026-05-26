{#
  Post-hook macro that propagates a model's `meta.share_view_name` config
  to the Snowflake table/view COMMENT, so the customer-facing share script
  in gokustats can read it and use it as the secure-view name override.

  Used by raw models whose pre-`<DB>.PROD_RAW` -> `RESULTS.EZ_METRICS_RAW`
  migration alias kept the asset name (e.g. AAVE.PROD_RAW.fact_aave_treasury).
  Without this override, the share script's position-1 strip rule would rename
  the customer-visible view (`ART_SHARE.AAVE.fact_aave_treasury` ->
  `ART_SHARE.AAVE.fact_treasury`).

  Usage in a model's config:

      {{ config(
          materialized = "view",
          snowflake_warehouse = "AAVE",
          database = "RESULTS",
          schema = "EZ_METRICS_RAW",
          meta = {"share_view_name": "fact_aave_treasury"},
          post_hook = "{{ set_share_view_name_comment() }}",
      ) }}

  The macro emits:

      COMMENT ON <TABLE|VIEW> RESULTS.EZ_METRICS_RAW.<NAME> IS
        'share_view_name=fact_aave_treasury';

  The gokustats share script (artemis_dagster/extract_load/misc_sources/
  snowflake_share/load_snowflake_share.py) parses this comment and uses the
  share_view_name as the override view name in ART_SHARE.<asset>.
#}
{% macro set_share_view_name_comment() %}
    {% if not execute %}
        {{ return("") }}
    {% endif %}

    {% set share_name = config.get("meta", {}).get("share_view_name") %}
    {% if not share_name %}
        {{ return("") }}
    {% endif %}

    {% set materialized = config.get("materialized") %}
    {% set obj_type = "VIEW" if materialized == "view" else "TABLE" %}

    COMMENT ON {{ obj_type }} {{ this }} IS 'share_view_name={{ share_name }}'
{% endmacro %}
