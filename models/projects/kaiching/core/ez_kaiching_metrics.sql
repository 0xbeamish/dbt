{{   
    config(
        materialized="incremental",
        snowflake_warehouse="KAICHING",
        database="KAICHING",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    ) 
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as ({{get_bam_data_for_application("kaiching", ["near"])}}),
    rolling_wau_mau as ({{get_rolling_active_address_metrics_by_app("kaiching", "near")}}),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'rolling_wau_mau'
            ]
        ) }}
    )
SELECT
    date_spine.date,
    fd.app,
    fd.friendly_name,
    fd.gas_usd,
    fd.txns,
    fd.daa,
    fd.new_users,
    fd.returning_users,
    rwa.mau,
    rwa.wau,
    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
FROM date_spine
left join fundamental_data as fd using (date)
left join rolling_wau_mau as rwa using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
