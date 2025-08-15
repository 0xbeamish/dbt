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
        tags=["ez_metrics"]
    )
 }}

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
    )
select
    date
    , 'bonkbot' as artemis_id

    -- Usage Data
    , dau
    , txns
    , volume

    -- Fee Data
    , fees

    -- Financial Statements
    , bonk_burned as burns_native

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on    
from letsbonk
where letsbonk.date < to_date(sysdate())