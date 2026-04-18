{{
    config(
        materialized="incremental",
        snowflake_warehouse="KRAKEN",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
    )
}}

/*
    Kraken vault TVL from Dune query 6778907.

    Landing table `raw_dune_kraken_vault_tvl` stores each day's row as JSON
    inside the `source_json` column (one landing row per extraction, with
    an array of daily rows). We lateral-flatten to produce one row per day,
    pick the latest extraction per day, and surface (date, vault_tvl).

    Column-name tolerance: Dune dashboards vary between `day` vs `date` and
    `tvl` vs `tvl_usd` vs `total_tvl`. We coalesce across the common variants
    so the model keeps working if the upstream query is edited.

    Incremental strategy: reprocess the last 7 days' worth of dates on every
    run. Dune query results can be restated retroactively (e.g. a price
    correction mid-week), so a short lookback keeps the data fresh without
    full-refreshing the whole history.
*/

with flattened as (
    select
        /* Dune query 6778907 returns `block_date` (ISO date string) + `ink_advanced_mv`
           (Ink L2 TVL in raw USD). Kept the legacy fallbacks for any future query edits. */
        coalesce(
            try_to_date(left(a.value:block_date::string, 10)),
            try_to_date(left(a.value:day::string, 10)),
            try_to_date(left(a.value:date::string, 10)),
            try_to_date(left(a.value:time::string, 10))
        ) as date,
        coalesce(
            a.value:ink_advanced_mv::float,
            a.value:tvl::float,
            a.value:tvl_usd::float,
            a.value:total_tvl::float,
            a.value:total_tvl_usd::float
        ) as vault_tvl,
        extraction_date
    from {{ source("PROD_LANDING", "raw_dune_kraken_vault_tvl") }},
    lateral flatten(input => parse_json(source_json)) a
)

select
    date,
    vault_tvl
from flattened
where date is not null
{% if is_incremental() %}
    and date > (select dateadd(day, -7, max(date)) from {{ this }})
{% endif %}
qualify row_number() over (
    partition by date
    order by extraction_date desc
) = 1
