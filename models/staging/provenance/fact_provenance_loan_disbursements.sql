{{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}

with latest as (
    select parse_json(source_json) as j
    from {{ source("PROD_LANDING", "raw_provenance_loan_ledger_disbursements_metric") }}
    order by extraction_date desc
    limit 1
),

-- Flatten the date-keyed JSON object
flattened as (
    select
        f.key as date_key,
        f.value as obj
    from latest,
        lateral flatten(input => j) f
),

raw_extract as (
    select
        try_to_date(date_key) as date,
        obj:"id"::string as id,
        obj:"base"::string as base_currency,
        obj:"amount"::float as amount,
        obj:"trend":"changeQuantity"::float as change_quantity,
        obj:"trend":"currentQuantity"::float as current_quantity,
        obj:"trend":"previousQuantity"::float as previous_quantity,
        obj:"trend":"percentage"::float as percentage,
        obj:"trend":"type"::string as trend_type,
        obj:"trend":"period"::string as trend_period
    from flattened
)

select
    date,
    id,
    base_currency,
    amount,
    change_quantity,
    current_quantity,
    previous_quantity,
    percentage,
    trend_type,
    trend_period
from raw_extract
where date is not null
order by date desc