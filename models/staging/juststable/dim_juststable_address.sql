{{
    config(
        materialized="table",
        snowflake_warehouse="JUSTSTABLE"
    )
}}

select
    'TRrY9fXGnfLmcp7ytkLmHiTpvYMHG6zUGF' as address
    , 'JustStable' as name
    , 'juststable' as artemis_application_id
    , 'tron' as chain
    , null as is_token
    , null as is_fungible
    , 'pool' as type
    , TO_TIMESTAMP_NTZ('2025-01-22 06:00:00') as last_updated
