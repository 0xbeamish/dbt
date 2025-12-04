{{ config(alias="raw_applications_seed", materialized="view") }}

select
    ARTEMIS_APPLICATION_ID,
    ARTEMIS_CATEGORY_ID,
    ARTEMIS_SUB_CATEGORY_ID,
    ARTEMIS_ID,
    COINGECKO_ID,
    ECOSYSTEM_ID,
    DEFILLAMA_PROTOCOL_ID,
    VISIBILITY,
    SYMBOL,
    ICON,
    APP_NAME,
    DESCRIPTION,
    WEBSITE_URL,
    GITHUB_URL,
    X_HANDLE,
    DISCORD_HANDLE,
    DEVELOPER_NAME,
    DEVELOPER_EMAIL,
    DEVELOPER_X_HANDLE,
    LAST_UPDATED_BY
from {{ ref("dim_applications_seed") }}

