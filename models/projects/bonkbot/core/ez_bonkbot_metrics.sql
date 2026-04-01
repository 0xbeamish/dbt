{{
    config(
        materialized='incremental',
        snowflake_warehouse='BONK',
        database='BONKBOT',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
 }}

{% set backfill_date = var("backfill_date", None) %}

with
    letsbonk as (
        SELECT
            date,
            bonk_burned,
            dau,
            txns,
            volume,
            fees
        FROM {{ ref('fact_bonkbot_metrics') }}
    ),
    date_spine as (
        {{ custom_date_spine(ctes_list=[
                'letsbonk'
            ]
        ) }}
    )
select
    date_spine.date
    , 'bonkbot' as artemis_id

    -- Usage Data
    , letsbonk.dau
    , letsbonk.txns
    , letsbonk.volume

    -- Fee Data
    , letsbonk.fees

    -- Financial Statements
    , letsbonk.bonk_burned as burns_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join letsbonk using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())