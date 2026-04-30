{{ config(materialized="table", snowflake_warehouse='DEVELOPER') }}

with recursive
    ecosystemrepositorieswithname as (
        select er.*, e.ecosystem_name, er.forked_from is not null is_forked
        from {{ source('ARTEMIS_REPLICATED_DEVELOPER', 'CORE_ECOSYSTEMREPOSITORIES') }} er
        left join {{ source('ARTEMIS_REPLICATED_DEVELOPER', 'CORE_ECOSYSTEMS') }} e on er.ecosystem_id = e.id
    ),
    subecosystemwithname as (
        select sr.*, e.ecosystem_name
        from {{ source('ARTEMIS_REPLICATED_DEVELOPER', 'CORE_SUBECOSYSTEMS') }} sr
        left join {{ source('ARTEMIS_REPLICATED_DEVELOPER', 'CORE_ECOSYSTEMS') }} e on sr.ecosystem_id = e.id
    ),
    recusion_ecosystems as (
        select distinct
            (a.ecosystem_name) as grandchild,
            a.ecosystem_name ecosystem_name,
            a.ecosystem_name middle_child,
            1 as num_descendent
        from
            (
                select distinct (ecosystem_name)
                from ecosystemrepositorieswithname
                union
                select distinct (ecosystem_name)
                from subecosystemwithname
                union
                select distinct (subecosystem_name)
                from subecosystemwithname
            ) as a
        union all
        (
            select
                grandchild,
                child.ecosystem_name ecosystem_name,
                child.subecosystem_name middle_child,
                num_descendent + 1
            from subecosystemwithname as child
            join
                recusion_ecosystems
                on recusion_ecosystems.ecosystem_name = child.subecosystem_name
        )
    ),
    subecosystems as (
        select ecosystem_name, grandchild as subecosystem_name
        from recusion_ecosystems
        group by ecosystem_name, subecosystem_name
    ),
    num_repos_table_with_forks as (
        select
            ecosystemrepositorieswithname.ecosystem_name,
            count(distinct(ecosystemrepositorieswithname.repo_full_name)) num_repos
        from ecosystemrepositorieswithname
        group by ecosystemrepositorieswithname.ecosystem_name
    ),
    num_repos_table_without_forks as (
        select
            ecosystemrepositorieswithname.ecosystem_name,
            count(distinct(ecosystemrepositorieswithname.repo_full_name)) num_repos
        from ecosystemrepositorieswithname
        where not is_forked
        group by ecosystemrepositorieswithname.ecosystem_name
    )
select
    max(core_ecosystems.id) as ecosystem_id,
    subecosystems.ecosystem_name,
    count(subecosystems.subecosystem_name) - 1 num_subecosystems,
    coalesce(sum(num_repos_table_with_forks.num_repos), 0) num_repos,
    coalesce(sum(num_repos_table_without_forks.num_repos), 0) num_repos_without_forks
from subecosystems
left join
    num_repos_table_with_forks
    on subecosystems.subecosystem_name = num_repos_table_with_forks.ecosystem_name
left join
    num_repos_table_without_forks
    on subecosystems.subecosystem_name = num_repos_table_without_forks.ecosystem_name
join core_ecosystems on subecosystems.ecosystem_name = core_ecosystems.ecosystem_name
group by subecosystems.ecosystem_name
order by num_repos desc
