Yep — this strongly points at how the macro is producing output, not the logic itself.

What’s actually happening

In your macro you’re printing SQL inside the macro body:

{{ prefix }}block_date >= ...
{% if ... %} OR ... {% endif %}


That’s fine when you call a macro in the SQL body of a model.

But inside config(incremental_predicates=[ ... ]), dbt is evaluating config values in a different rendering pathway. Some values get rendered more than once, and macros that emit template output (instead of explicitly returning a string) can cause dbt/Jinja to re-enter rendering and blow the stack → maximum recursion depth exceeded.

So the fix is: do not “print” SQL from the macro. Build a string and return() it.

Fix: rewrite the macro to return() a single string

Drop this in macros/...sql and use it exactly the same way:

{% macro build_chain_event_date_pred_filter(lookback_days, force_full_chains=[], force_full_events=[], chain_ids={}) %}

  {%- set prefix = "dbt_internal_dest." -%}

  {# optional hardcoded fallback #}
  {%- set static_chain_ids = {
      'ethereum': 'f38cb808e213b4972ff42b8af9a04bf6',
      'kaia':     'd9545e96092966f6949d02c0f0bddc3b',
      'abstract': 'f620499289ab02abf7a0b2c061ea3789'
  } -%}

  {# merge user-provided mapping on top of static mapping #}
  {%- set all_chain_ids = {} -%}
  {%- do all_chain_ids.update(static_chain_ids) -%}
  {%- if chain_ids is mapping -%}
    {%- do all_chain_ids.update(chain_ids) -%}
  {%- endif -%}

  {%- set clauses = [] -%}

  {%- do clauses.append(
      prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate())"
  ) -%}

  {%- if force_full_chains | length > 0 -%}
    {%- set ids = [] -%}
    {%- for chain in force_full_chains -%}
      {%- set cid = all_chain_ids.get(chain) -%}
      {%- if cid is none -%}
        {{ exceptions.raise_compiler_error(
          "force_full_chains contains '" ~ chain ~ "' but no chain_id mapping exists. " ~
          "Provide var('chain_ids') or add it to static_chain_ids."
        ) }}
      {%- endif -%}
      {%- do ids.append("'" ~ cid ~ "'") -%}
    {%- endfor -%}
    {%- do clauses.append(prefix ~ "artemis_chain_id IN (" ~ (ids | join(", ")) ~ ")") -%}
  {%- endif -%}

  {%- if force_full_events | length > 0 -%}
    {%- do clauses.append(
      prefix ~ "topic_0 IN ('" ~ (force_full_events | join("','")) ~ "')"
    ) -%}
  {%- endif -%}

  {%- do return(clauses | join(" OR ")) -%}

{% endmacro %}

Why this works

Config evaluation wants a string value.

return() gives dbt a single scalar string immediately.

No “printed” Jinja output for dbt to accidentally re-render / re-parse / re-enter.

Update your call site (optional but recommended)

Pass the mapping (even if empty) so you can remove hardcoding later:

incremental_predicates=[
  build_chain_event_date_pred_filter(
    lookback_days,
    force_full_chains,
    force_full_events,
    var('chain_ids', {})
  ),
  "dbt_internal_dest.artemis_chain_id in (select distinct artemis_chain_id from dbt_internal_source)"
],

One more landmine you were close to hitting

Your original dict access:

static_chain_ids[chain]


If someone passes a chain that isn’t in the dict, you don’t get a clean compiler error. You can get weird Jinja undefined behavior (and in some dbt contexts that can contribute to recursion-y stack traces). The rewritten version forces a hard failure with a readable message.

If you paste the return() version in and re-run dbt compile, it should stop the recursion immediately. If it still doesn’t, the next place I’d look is any macro used in config that prints output instead of returning it (same pattern).