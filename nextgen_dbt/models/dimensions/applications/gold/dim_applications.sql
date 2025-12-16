{{ config(
    alias="dim_applications",
    materialized="incremental",
    unique_key="change_id",
    incremental_strategy="merge",
    snowflake_warehouse="NEXT_GEN_XL"
) }}

with combined_sources as (
    select *
    from {{ ref("silver_applications_manual") }}
    {% if is_incremental() %}
        where change_id not in (select change_id from {{ this }})
    {% endif %}

    union all

    select *
    from {{ ref("silver_applications_seed") }}
    {% if is_incremental() %}
        where change_id not in (select change_id from {{ this }})
    {% endif %}
),
deduplicated as (
    select *
    from combined_sources
    qualify row_number() over (
        partition by application_id, effective_start_ts
        order by source_rank
    ) = 1
)

select
    change_id,
    application_sk,
    application_id,
    category_code,
    sub_category_code,
    legacy_artemis_id,
    coingecko_id,
    ecosystem_id,
    defillama_protocol_id,
    is_visible,
    token_symbol,
    icon_url,
    app_name,
    description,
    website_url,
    github_url,
    x_handle,
    discord_handle,
    developer_org,
    developer_contact_email,
    developer_contact_x,
    last_updated_by,
    effective_start_ts,
    effective_end_ts,
    is_current,
    source_system,
    source_rank,
    ingested_at,
    attribute_hash
from deduplicated

