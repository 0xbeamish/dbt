{% macro get_fundamental_data_for_chain_by_application(chain, model_version='') %}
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
                app
            from {{ ref(model_name) }}
            where {% if chain == 'sei' %}1=1{% else %}not equal_null(category, 'EOA'){% endif %} and app is not null
            and raw_date < to_date(sysdate())
            group by app, {% if chain == 'sei' %}coalesce(account_abstraction_sca, from_address){% else %}from_address{% endif %}
        ),
        new_users as (
            select count(distinct user_address) as new_users, app, start_date
            from min_date
            group by start_date, app
        ),
        bot as (
            select
                raw_date,
                app,
                {% if chain == 'sei' %}
                    count(distinct coalesce(account_abstraction_sca, from_address)) as low_sleep_users,
                {% else %}
                    count(distinct from_address) as low_sleep_users,
                {% endif %}
                count(*) as tx_n
            from {{ ref(model_name) }}
            where user_type = 'LOW_SLEEP' and app is not null
            and raw_date < to_date(sysdate())
            group by user_type, raw_date, app
        ),
        sybil as (
            select
                raw_date,
                app,
                {% if chain == 'sei' %}
                    count(distinct coalesce(account_abstraction_sca, from_address)) as sybil_users,
                {% else %}
                    count(distinct from_address) as sybil_users,
                {% endif %}
                count(*) as tx_n
            from {{ ref(model_name) }}
            where engagement_type = 'sybil'
            and raw_date < to_date(sysdate())
            group by engagement_type, raw_date, app
        ),
        real_users as (
            select
                app,
                {% if chain == 'sei' %}
                    coalesce(account_abstraction_sca, from_address) as user_address
                {% else %}
                    from_address as user_address
                {% endif %}
            from {{ ref(model_name) }}
                where {% if chain == 'sei' %}1=1{% else %}not equal_null(category, 'EOA'){% endif %}
                and app is not null
                and raw_date < to_date(sysdate())
                group by app, {% if chain == 'sei' %}coalesce(account_abstraction_sca, from_address){% else %}from_address{% endif %}
                having count(*) >= 2 and sum(gas_usd) > 0.0001
            ),
        agg_data as (
            select
                raw_date,
                m.app,
                max(chain) as chain,
                max(friendly_name) friendly_name,
                max(category) category,
                max(sub_category) as sub_category,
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
                and m.app = ru.app
            where {% if chain == 'sei' %}1=1{% else %}not equal_null(category, 'EOA'){% endif %} and m.app is not null
            and raw_date < to_date(sysdate())
            group by raw_date, m.app
        )
    select
        agg_data.raw_date::date as date,
        agg_data.app,
        chain,
        friendly_name,
        category,
        sub_category,
        gas,
        gas_usd,
        txns,
        dau,
        contract_count,
        real_users,
        (dau - new_users) as returning_users,
        new_users,
        low_sleep_users,
        (dau - low_sleep_users) as high_sleep_users,
        sybil_users,
        (dau - sybil_users) as non_sybil_users
    from agg_data
    left join
        new_users
        on equal_null(agg_data.app, new_users.app)
        and agg_data.raw_date = new_users.start_date
    left join
        bot on equal_null(agg_data.app, bot.app) and agg_data.raw_date = bot.raw_date
    left join
        sybil
        on equal_null(agg_data.app, sybil.app)
        and agg_data.raw_date = sybil.raw_date
    qualify row_number() over (partition by date, agg_data.app, chain order by date) = 1
{% endmacro %}
