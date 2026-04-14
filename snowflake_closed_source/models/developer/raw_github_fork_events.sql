{{
    config(
        materialized="incremental",
        unique_key=["id"],
        snowflake_warehouse="DEVELOPER",
    )
}}

-- Get all PushEvent records from Cyberysyn data, dedup to get rid of duplicate IDs
SELECT
    *
FROM {{ source('CYBERSYN_GITHUB_ARCHIVE', 'GITHUB_EVENTS') }}
WHERE
    type = 'ForkEvent'
    {% if is_incremental() %}
        -- this filter will only be applied on an incremental run
        and load_date >= (SELECT MAX(load_date) FROM {{ this }})
    {% endif %}
QUALIFY ROW_NUMBER() OVER (PARTITION BY id ORDER BY load_date DESC) = 1
