{{ config(alias="raw_applications_manual", materialized="view") }}

select
    parquet_raw:ARTEMIS_APPLICATION_ID::string as ARTEMIS_APPLICATION_ID,
    parquet_raw:ARTEMIS_CATEGORY_ID::string as ARTEMIS_CATEGORY_ID,
    parquet_raw:ARTEMIS_SUB_CATEGORY_ID::string as ARTEMIS_SUB_CATEGORY_ID,
    parquet_raw:ARTEMIS_ID::string as ARTEMIS_ID,
    parquet_raw:COINGECKO_ID::string as COINGECKO_ID,
    parquet_raw:ECOSYSTEM_ID::string as ECOSYSTEM_ID,
    parquet_raw:DEFILLAMA_PROTOCOL_ID::string as DEFILLAMA_PROTOCOL_ID,
    parquet_raw:VISIBILITY::string as VISIBILITY,
    parquet_raw:SYMBOL::string as SYMBOL,
    parquet_raw:ICON::string as ICON,
    parquet_raw:APP_NAME::string as APP_NAME,
    parquet_raw:DESCRIPTION::string as DESCRIPTION,
    parquet_raw:WEBSITE_URL::string as WEBSITE_URL,
    parquet_raw:GITHUB_URL::string as GITHUB_URL,
    parquet_raw:X_HANDLE::string as X_HANDLE,
    parquet_raw:DISCORD_HANDLE::string as DISCORD_HANDLE,
    parquet_raw:DEVELOPER_NAME::string as DEVELOPER_NAME,
    parquet_raw:DEVELOPER_EMAIL::string as DEVELOPER_EMAIL,
    parquet_raw:DEVELOPER_X_HANDLE::string as DEVELOPER_X_HANDLE,
    parquet_raw:LAST_UPDATED_BY::string as LAST_UPDATED_BY,
    parquet_raw:LAST_UPDATED_TIMESTAMP::timestamp as LAST_UPDATED_TIMESTAMP
from {{ source("LANDING_MANUAL_APPLICATIONS", "raw_manually_labeled_applications_parquet") }}

