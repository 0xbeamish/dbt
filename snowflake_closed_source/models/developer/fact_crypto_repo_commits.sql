-- Pushes to repos that are
-- Refresh every day for now because new repos can get added
-- after DEV_ECOSYSTEMS_METADATA is updated
{{
    config(
        materialized="incremental",
        snowflake_warehouse="ANALYTICS_XL",
        unique_key=["id", "ecosystem_id"]
    )
}}
SELECT
    a.*,
    -- Repo can be part of multiple ecosystems, so including ecosystem_id and last_updated
    b.ecosystem_id,
    b.last_updated::TIMESTAMP_NTZ(9) AS last_updated
FROM {{ ref('raw_github_push_events') }} a
INNER JOIN {{ source('ARTEMIS_REPLICATED_DEVELOPER', 'CORE_ECOSYSTEMREPOSITORIES') }} b
    ON a.repo_name = b.repo_full_name
WHERE
    1=1
    {% if is_incremental() %}
        and load_date >= (SELECT MAX(load_date) FROM {{ this }}) OR
        -- Do a full refresh on Mondays once the mapping is updated
        IFF(DAYOFWEEKISO(current_date()) = 1, TRUE, FALSE)
    {% endif %}
QUALIFY ROW_NUMBER() OVER (PARTITION BY a.id, b.ecosystem_id ORDER BY created_at_timestamp DESC) = 1
