{{ config(indexes=[{"columns": ["date"]}], snowflake_warehouse='DEVELOPER') }}

select
    devs.date,
    metadata.ecosystem_id,
    metadata.ecosystem_name,
    metadata.num_subecosystems,
    metadata.num_repos_without_forks num_repos,
    commits.curr_val commits,
    commits.one_month_growth_pct commits_one_month_growth_pct,
    commits.three_month_growth_pct commits_three_month_growth_pct,
    devs.curr_val devs,
    devs.one_month_growth_pct devs_one_month_growth_pct,
    devs.three_month_growth_pct devs_three_month_growth_pct
from {{ ref("dev_ecosystems_metadata") }} as metadata
left join
    {{ ref("devs_without_forks") }} as devs on metadata.ecosystem_id = devs.ecosystem_id
left join
    {{ ref("commits_without_forks") }} as commits
    on metadata.ecosystem_id = commits.ecosystem_id
    and devs.date = commits.date
where devs.date is null or devs.date > current_date - interval '3 months'
