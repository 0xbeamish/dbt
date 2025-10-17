    {{ config(materialized="table", snowflake_warehouse="PROVENANCE") }}


    with latest as (
        select parse_json(source_json) as j
        from {{ source("PROD_LANDING", "raw_provenance_pulse_dump") }}
        order by extraction_date desc
        limit 1
    )
    , hits as (
    -- Recursively walk the JSON tree and pick metric objects by type
        select f.value as obj
            from latest,
            lateral flatten(input => j, recursive => true) f
        where f.value:"type"::string = 'PULSE_TRADE_SETTLEMENT_METRIC'
    )
    , raw_extract as (
        select
            try_to_date(obj:"cache_date"::string) as date,
            obj:"data":"asset_subtype"::string as asset_subtype,
            obj:"data":"base"::string as base_currency,
            obj:"data":"amount"::float as amount,
            obj:"data":"trend":"change_quantity"::float as change_quantity,
            obj:"data":"trend":"current_quantity"::float as current_quantity,
            obj:"data":"trend":"previous_quantity"::float as previous_quantity,
            obj:"data":"trend":"percentage"::float as percentage,
            obj:"data":"trend":"type"::string as trend_type,
            obj:"data":"trend":"period"::string as trend_period
        from hits
    )
    select
        date
        , asset_subtype
        , base_currency
        , max_by(amount, date) as amount
        , max_by(change_quantity, date) as change_quantity
        , max_by(current_quantity, date) as current_quantity
        , max_by(previous_quantity, date) as previous_quantity
        , max_by(percentage, date) as percentage
        , max_by(trend_type, date) as trend_type
        , max_by(trend_period, date) as trend_period
    from raw_extract
    group by date, asset_subtype, base_currency
    order by date desc