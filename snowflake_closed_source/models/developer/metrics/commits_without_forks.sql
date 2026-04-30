{{ config(materialized="table", snowflake_warehouse='DEVELOPER') }}

with
    core_commits as (
        select
            curr_commits.ecosystem_id,
            curr_commits.date,
            coalesce(curr_commits.val, 0) curr_val,
            coalesce(one_month_ago_commits.val, 0) one_month_ago_val,
            coalesce(three_month_ago_commits.val, 0) three_month_ago_val
        from {{ ref('ez_weekly_commits_core_ecosystem_without_forks_v2')}} as curr_commits
        left join
            {{ ref('ez_weekly_commits_core_ecosystem_without_forks_v2') }} one_month_ago_commits
            on curr_commits.ecosystem_id = one_month_ago_commits.ecosystem_id
            and curr_commits.date - interval '4 week' = one_month_ago_commits.date
        left join
            {{ ref('ez_weekly_commits_core_ecosystem_without_forks_v2') }} three_month_ago_commits
            on curr_commits.ecosystem_id = three_month_ago_commits.ecosystem_id
            and curr_commits.date - interval '12 week' = three_month_ago_commits.date
    ),
    sub_commits as (
        select
            curr_commits.ecosystem_id,
            curr_commits.date,
            coalesce(curr_commits.val, 0) curr_val,
            coalesce(one_month_ago_commits.val, 0) one_month_ago_val,
            coalesce(three_month_ago_commits.val, 0) three_month_ago_val
        from {{ ref('ez_weekly_commits_subecosystem_without_forks_v2') }} curr_commits
        left join
            {{ ref('ez_weekly_commits_subecosystem_without_forks_v2') }} one_month_ago_commits
            on curr_commits.ecosystem_id = one_month_ago_commits.ecosystem_id
            and curr_commits.date - interval '4 week' = one_month_ago_commits.date
        left join
            {{ ref('ez_weekly_commits_subecosystem_without_forks_v2') }} three_month_ago_commits
            on curr_commits.ecosystem_id = three_month_ago_commits.ecosystem_id
            and curr_commits.date - interval '12 week' = three_month_ago_commits.date
    ),
    snapshot as (
        select
            greatest(core_commits.date, sub_commits.date) date,
            greatest(core_commits.ecosystem_id, sub_commits.ecosystem_id) ecosystem_id,
            coalesce(core_commits.curr_val, 0)
            + coalesce(sub_commits.curr_val, 0) curr_val,
            coalesce(core_commits.one_month_ago_val, 0)
            + coalesce(sub_commits.one_month_ago_val, 0) one_month_ago_val,
            coalesce(core_commits.three_month_ago_val, 0)
            + coalesce(sub_commits.three_month_ago_val, 0) three_month_ago_val
        from core_commits
        full outer join
            sub_commits
            on sub_commits.date = core_commits.date
            and sub_commits.ecosystem_id = core_commits.ecosystem_id
    )
select
    date,
    ecosystem_id,
    curr_val,
    one_month_ago_val,
    (curr_val - one_month_ago_val)::decimal
    / nullif(one_month_ago_val, 0)::decimal
    * 100 one_month_growth_pct,
    three_month_ago_val,
    (curr_val - three_month_ago_val)::decimal
    / nullif(three_month_ago_val, 0)::decimal
    * 100 three_month_growth_pct
from snapshot
