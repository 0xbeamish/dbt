{{
    config(
        materialized="view",
        database="GOLD",
        schema="EQUITIES",
        snowflake_warehouse="EQUITIES_XS",
        tags=["nextgen_equities", "qa"],
        group="nextgen_equities"
    )
}}

/*
    Per-row QA state for equity metrics.

    Joins the post-temporal fact table to the agent's PENDING_CORRECTIONS
    landing table (single source of truth for the state machine) and derives
    a canonical `state` column.

    The agent and the admin UI both read this view to know what to do with
    a given (ticker, fiscal_year, fiscal_period, artemis_metric) row:

      state = 'unverified'      → agent has never audited this row
                                   → agent should audit
      state = 'pending_review'  → agent flagged 'incorrect', awaiting human
                                   → agent should NOT re-audit
                                   → admin UI inbox shows it
      state = 'cannot_verify'   → agent could not find sources
                                   → agent re-audits each run; admin UI also shows
      state = 'corrected_live'  → human approved, value already propagated
                                   downstream by dbt
      state = 'corrected_in_flight' → human approved, dbt hasn't rebuilt the
                                   fact table yet (transient)
      state = 'correct'         → agent or human asserted no change needed
      state = 'rejected'        → human dismissed the agent's flag
      state = 'stale_verdict'   → upstream value changed since the verdict
                                   was recorded → re-audit
      state = 'corrected_then_restated' → an approved correction was
                                   superseded by a later upstream restatement
                                   → re-audit

    Sources:
      ref('fact_equities_internal_financial_metrics_post_temporal')
      source('DLT_QA_CORRECTIONS', 'BG_AGENT_PENDING_CORRECTIONS')
*/

with post_temporal as (
    select
        ticker,
        company_name,
        fiscal_year,
        fiscal_period,
        artemis_metric,
        value,
        unit,
        ingested_at
    from {{ ref('fact_equities_internal_financial_metrics_post_temporal') }}
    where ticker is not null
      and artemis_metric is not null
      and value is not null
),

{# Latest correction per (ticker, fy, fp, metric). Keep the row most recently
   decided (by human if any, else most recently audited). #}
latest_pending as (
    select
        correction_id,
        run_id,
        ticker,
        fiscal_year,
        fiscal_period,
        artemis_metric,
        current_value,
        proposed_value,
        unit       as pending_unit,
        agent_verdict,
        verdict,
        reasoning,
        sources,
        decided_by,
        decided_at,
        created_at as pending_created_at
    from {{ source('DLT_QA_CORRECTIONS', 'BG_AGENT_PENDING_CORRECTIONS') }}
    qualify row_number() over (
        partition by ticker, fiscal_year, fiscal_period, artemis_metric
        order by coalesce(decided_at, created_at) desc
    ) = 1
)

select
    s.ticker,
    s.company_name,
    s.fiscal_year,
    s.fiscal_period,
    s.artemis_metric,
    s.value,
    s.unit,
    s.ingested_at,

    {# Most recent correction context (NULL if never audited) #}
    p.correction_id,
    p.run_id,
    p.current_value,
    p.proposed_value,
    p.agent_verdict,
    p.verdict,
    p.reasoning,
    p.sources,
    p.decided_by,
    p.decided_at,
    p.pending_created_at,

    {# Derived state — see header for semantics.
       Numeric tolerance: p.* (FLOAT, from agent) and s.value (NUMBER(38,10),
       from _post_temporal). Cross-type compare → 1e-9 epsilon. #}
    case
        when p.correction_id is null then 'unverified'

        {# Approved correction is already live downstream #}
        when p.verdict = 'corrected' and abs(p.proposed_value - s.value) < 1e-9 then 'corrected_live'

        {# Approved correction; dbt hasn't rebuilt fact_* yet #}
        when p.verdict = 'corrected' and abs(p.current_value  - s.value) < 1e-9 then 'corrected_in_flight'

        when p.verdict = 'correct'        and abs(p.current_value - s.value) < 1e-9 then 'correct'
        when p.verdict = 'rejected'       and abs(p.current_value - s.value) < 1e-9 then 'rejected'
        when p.verdict = 'incorrect'      and abs(p.current_value - s.value) < 1e-9 then 'pending_review'
        when p.verdict = 'cannot_verify'  and abs(p.current_value - s.value) < 1e-9 then 'cannot_verify'

        {# Approved correction superseded by an upstream restatement #}
        when p.verdict = 'corrected' then 'corrected_then_restated'

        {# Verdict exists but value moved since audit time → re-audit #}
        else 'stale_verdict'
    end as state

from post_temporal s
left join latest_pending p
    on  p.ticker         = s.ticker
    and p.fiscal_year    = s.fiscal_year
    and p.fiscal_period  = s.fiscal_period
    and p.artemis_metric = s.artemis_metric
