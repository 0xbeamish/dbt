{{ config(materialized="table", snowflake_warehouse='DEVELOPER') }}

with
    core_devs as (
        select
            curr_devs.ecosystem_id,
            curr_devs.date,
            coalesce(curr_devs.val, 0) curr_val,
            coalesce(one_month_ago_devs.val, 0) one_month_ago_val,
            coalesce(three_month_ago_devs.val, 0) three_month_ago_val
        from {{ ref('ez_weekly_devs_core_ecosystem_without_forks_v2') }} curr_devs
        left join
            {{ ref('ez_weekly_devs_core_ecosystem_without_forks_v2') }} one_month_ago_devs

            on curr_devs.ecosystem_id = one_month_ago_devs.ecosystem_id
            and curr_devs.date - interval '4 week' = one_month_ago_devs.date
        left join
            {{ ref('ez_weekly_devs_core_ecosystem_without_forks_v2') }} three_month_ago_devs
            on curr_devs.ecosystem_id = three_month_ago_devs.ecosystem_id
            and curr_devs.date - interval '12 week' = three_month_ago_devs.date
    ),
    sub_devs as (
        select
            curr_devs.ecosystem_id,
            curr_devs.date,
            coalesce(curr_devs.val, 0) curr_val,
            coalesce(one_month_ago_devs.val, 0) one_month_ago_val,
            coalesce(three_month_ago_devs.val, 0) three_month_ago_val
        from {{ ref('ez_weekly_devs_subecosystem_without_forks_v2') }} curr_devs
        left join
            {{ ref('ez_weekly_devs_subecosystem_without_forks_v2') }} one_month_ago_devs
            on curr_devs.ecosystem_id = one_month_ago_devs.ecosystem_id
            and curr_devs.date - interval '4 week' = one_month_ago_devs.date
        left join
            {{ ref('ez_weekly_devs_subecosystem_without_forks_v2') }}  three_month_ago_devs
            on curr_devs.ecosystem_id = three_month_ago_devs.ecosystem_id
            and curr_devs.date - interval '12 week' = three_month_ago_devs.date
    ),
    snapshot as (
        select
            greatest(core_devs.date, sub_devs.date) date,
            greatest(core_devs.ecosystem_id, sub_devs.ecosystem_id) ecosystem_id,
            coalesce(core_devs.curr_val, 0) + coalesce(sub_devs.curr_val, 0) curr_val,
            coalesce(core_devs.one_month_ago_val, 0)
            + coalesce(sub_devs.one_month_ago_val, 0) one_month_ago_val,
            coalesce(core_devs.three_month_ago_val, 0)
            + coalesce(sub_devs.three_month_ago_val, 0) three_month_ago_val
        from core_devs
        full outer join
            sub_devs
            on sub_devs.date = core_devs.date
            and sub_devs.ecosystem_id = core_devs.ecosystem_id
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
