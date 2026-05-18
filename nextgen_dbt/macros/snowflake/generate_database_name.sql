{# Append `_DEV` to allowlisted databases when running against the dev target. #}
{# Allowlist is `vars.dev_clone_databases` in dbt_project.yml — keep in sync   #}
{# with DATABASES_TO_CLONE in gokustats-back-end's dev_clone.py asset.         #}

{% macro generate_database_name(custom_database_name=none, node=none) -%}
    {#-
      `resolved` mirrors dbt's *default* generate_database_name behavior: prefer
      the model's `+database:` override when set, otherwise fall back to the
      profile's `database:` field (`PC_DBT_DB` in this project). It's the
      database name dbt would have used WITHOUT this macro — i.e., the real
      destination. We then check whether THAT name is in the allowlist:

        +database: GOLD       -> resolved = "GOLD"        -> in allowlist -> GOLD_DEV
        +database: TRANSFORM  -> resolved = "TRANSFORM"   -> not allowed  -> TRANSFORM
        (no +database:)       -> resolved = "PC_DBT_DB"   -> not allowed  -> PC_DBT_DB

      Using `resolved` (not raw `custom_database_name`) makes the allowlist
      semantically correct for models without `+database:` — None can never be
      in a list of strings, so the behavior happens to match, but being
      explicit avoids future footguns if anyone adds PC_DBT_DB to the
      allowlist.
    -#}
    {%- set resolved = custom_database_name if custom_database_name is not none else target.database -%}

    {%- if target.name == 'dev' and resolved in var('dev_clone_databases', []) -%}
        {{ resolved }}_DEV
    {%- else -%}
        {{ resolved }}
    {%- endif -%}
{%- endmacro %}
