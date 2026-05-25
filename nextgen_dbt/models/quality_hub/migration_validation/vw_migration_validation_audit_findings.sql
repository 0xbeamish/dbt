{{ config(
    alias="vw_migration_validation_audit_findings",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    Audit findings — counts from the `validate-stablecoin-contracts` audit + sibling sweeps,
    bucketed by severity, over time.

    Phase 1 SCAFFOLD — the audit persistence pattern is not yet implemented in this repo
    (the validate-stablecoin-contracts skill is on a separate branch per master plan A5).
    When the persistence target lands, this view selects from it directly.

    Recommended path (pending audit-persistence PR):
      Audit results land in `CORE.QUALITY_HUB.AUDIT_FINDINGS_RAW` (or a similar table).
      This view groups by (run_at, audit_name, severity) and emits counts.

    Returns zero rows until the upstream audit table exists.

    Cross-ref: Lens B §1.2 row 6; master plan §11 A5 follow-ups.
#}

select
    cast(null as timestamp_ntz) as run_at,
    cast(null as varchar)       as audit_name,
    cast(null as varchar)       as severity,
    cast(null as number)        as finding_count
where 1 = 0
