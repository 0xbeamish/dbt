{{ config(materialized="table", snowflake_warehouse='defillama') }}
with
    max_extraction as (
        select max(extraction_date) as max_date
        from {{ source("PROD_LANDING", "raw_defillama_protocol_data") }}
    ),
    protocol_data as (
        select extraction_date::date as date, parse_json(source_json) as data
        from {{ source("PROD_LANDING", "raw_defillama_protocol_data") }}
        where extraction_date = (select max_date from max_extraction)
    ),
    flattened_data as (
        select
            date,
            value:"id"::string as id,
            value:"name"::string as name,
            value:"symbol"::string as symbol,
            value:"chain"::string as chain,
            value:"logo"::string as logo,
            value:"twitter"::string as twitter,
            value:"url"::string as url,
            value:"gecko_id"::string as gecko_id,
            value:"category"::string as category,
            value:"slug"::string as slug,
            value:"parentProtocol"::string as parent_protocol
        from protocol_data, lateral flatten(input => data)
        where value:"id"::string regexp '^[0-9]+$'
    )
    , overrides as (
        select
            original_id
            , original_symbol
            , new_symbol
        from {{ ref('defillama_protocol_overrides_seed') }}
    )
select
    f.date
    , f.id
    , f.name
    , coalesce(o.new_symbol, f.symbol) as symbol
    , f.chain
    , f.logo
    , f.twitter
    , f.url
    , f.gecko_id
    , f.category
    , f.slug
    , f.parent_protocol
from flattened_data f
left join overrides o
    on f.id = o.original_id
   and f.symbol = o.original_symbol
