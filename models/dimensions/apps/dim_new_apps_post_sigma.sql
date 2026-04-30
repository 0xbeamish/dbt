{{ config(snowflake_warehouse='LABELING') }}

with sigma_apps as (
    select
        namespace,
        friendly_name,
        sub_category,
        category,
        coingecko_id,
        parent_namespace,
        artemis_id,
        ecosystem_id,
        try_cast(defillama_protocol_id::varchar as integer) as defillama_protocol_id,
        symbol,
        null::timestamp_ntz as last_updated_timestamp,
        1 as priority
    from {{ source("SIGMA", "sigma_add_new_app") }}
    where namespace is not null
),
frontend_apps as (
    select
        artemis_application_id as namespace,
        app_name as friendly_name,
        artemis_sub_category_id as sub_category,
        artemis_category_id as category,
        coingecko_id,
        null as parent_namespace,
        artemis_id,
        ecosystem_id,
        try_cast(defillama_protocol_id::varchar as integer) as defillama_protocol_id,
        symbol,
        last_updated_timestamp,
        2 as priority
    from {{ ref("dim_all_frontend_labeled_applications_changelog") }}
    where artemis_application_id is not null
        and last_updated_by ilike '%@artemisanalytics.%'
),
all_apps as (
    select * from sigma_apps
    union all
    select * from frontend_apps
)
select
    namespace,
    friendly_name,
    sub_category,
    category,
    coingecko_id,
    parent_namespace,
    artemis_id,
    ecosystem_id,
    defillama_protocol_id,
    symbol
from all_apps
qualify row_number() over (partition by namespace order by priority, last_updated_timestamp desc nulls last, friendly_name nulls last) = 1
