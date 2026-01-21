{% macro get_fundamental_data_for_chain_by_subcategory(chain, model_version='') %}
{% set model_name = "fact_" ~ chain ~ "_transactions" ~ ("_v2" if model_version == "v2" else "") %}
    with
        min_date as (
            select 
                min(raw_date) as start_date,
                {% if chain == 'sei' %}
                    coalesce(account_abstraction_sca, from_address) as user_address,
                {% else %}
                    from_address as user_address,
                {% endif %}
                category, 
                sub_category
            from {{ ref(model_name) }}
            where raw_date < to_date(sysdate())
            group by sub_category, category, {% if chain == 'sei' %}coalesce(account_abstraction_sca, from_address){% else %}from_address{% endif %}
        ),
        new_users as (
            select count(distinct user_address) as new_users, category, sub_category, start_date
            from min_date
            group by start_date, category, sub_category
        ),
        bot as (
            select
                raw_date,
                category,
                sub_category,
                {% if chain == 'sei' %}
                    count(distinct coalesce(account_abstraction_sca, from_address)) as low_sleep_users,
                {% else %}
                    count(distinct from_address) as low_sleep_users,
                {% endif %}
                count(*) as tx_n
            from {{ ref(model_name) }}
            where user_type = 'LOW_SLEEP'
            and raw_date < to_date(sysdate())
            {% if is_incremental() %}
                and raw_date >= (select dateadd('day', -3, max(date)) from {{ this }})
            {% endif %}
            group by user_type, raw_date, category, sub_category
        ),
        sybil as (
            select
                raw_date,
                category,
                sub_category,
                {% if chain == 'sei' %}
                    count(distinct coalesce(account_abstraction_sca, from_address)) as sybil_users,
                {% else %}
                    count(distinct from_address) as sybil_users,
                {% endif %}
                count(*) as tx_n
            from {{ ref(model_name) }}
            where engagement_type = 'sybil'
            and raw_date < to_date(sysdate())
            {% if is_incremental() %}
                and raw_date >= (select dateadd('day', -3, max(date)) from {{ this }})
            {% endif %}
            group by engagement_type, raw_date, category, sub_category
        ),
        real_users as (
            select
                -- Define a grouping key depending on whether app is null
                COALESCE(app, contract_address) AS group_key,
                {% if chain == 'sei' %}
                    coalesce(account_abstraction_sca, from_address) as user_address
                {% else %}
                    from_address as user_address
                {% endif %}
            from {{ ref(model_name) }}
                where raw_date < to_date(sysdate())
                group by {% if chain == 'sei' %}coalesce(account_abstraction_sca, from_address){% else %}from_address{% endif %}, group_key
                having count(*) >= 2 and sum(gas_usd) > 0.0001
            ),
        agg_data as (
            select
                raw_date,
                m.category,
                m.sub_category,
                max(chain) as chain,
                sum(tx_fee) gas,
                sum(gas_usd) gas_usd,
                {% if chain == 'sei' %}
                    count(distinct tx_hash) txns,
                    count(distinct coalesce(m.account_abstraction_sca, m.from_address)) dau,
                {% else %}
                    count(*) txns,
                    count(distinct m.from_address) dau,
                {% endif %}
                count(distinct contract_address) contract_count,
                count(distinct ru.user_address) real_users
            from {{ ref(model_name) }} m
            left join real_users ru
                on {% if chain == 'sei' %}coalesce(m.account_abstraction_sca, m.from_address) = ru.user_address{% else %}m.from_address = ru.user_address{% endif %}
                and coalesce(m.app, m.contract_address) = ru.group_key
            where raw_date < to_date(sysdate())
            group by raw_date, m.category, m.sub_category
        )
    select
        agg_data.raw_date::date as date,
        ifnull(agg_data.category, 'Unlabeled') as category,
        ifnull(agg_data.sub_category, 'Unlabeled') as sub_category,
        chain,
        gas,
        gas_usd,
        txns,
        dau,
        contract_count,
        real_users,
        (dau - coalesce(new_users, 0)) as returning_users,
        coalesce(new_users, 0) as new_users,
        low_sleep_users,
        (dau - low_sleep_users) as high_sleep_users,
        sybil_users,
        (dau - sybil_users) as non_sybil_users
    from agg_data
    left join
        new_users
        on equal_null(agg_data.category, new_users.category)
        and equal_null(agg_data.sub_category, new_users.sub_category)
        and agg_data.raw_date = new_users.start_date
    left join
        bot
        on equal_null(agg_data.category, bot.category)
        and equal_null(agg_data.sub_category, bot.sub_category)
        and agg_data.raw_date = bot.raw_date
    left join
        sybil
        on equal_null(agg_data.category, sybil.category)
        and equal_null(agg_data.sub_category, sybil.sub_category)
        and agg_data.raw_date = sybil.raw_date
    qualify row_number() over (partition by date, ifnull(agg_data.category, 'Unlabeled'), ifnull(agg_data.sub_category, 'Unlabeled'), chain order by date) = 1
{% endmacro %}
