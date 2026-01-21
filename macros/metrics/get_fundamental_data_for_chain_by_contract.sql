{% macro get_fundamental_data_for_chain_by_contract(chain, model_version='') %}
{% set model_name = "fact_" ~ chain ~ "_transactions" ~ ("_v2" if model_version == "v2" else "") %}
    with
        real_users as (
            select
                contract_address,
                {% if chain == 'sei' %}
                    coalesce(account_abstraction_sca, from_address) as user_address
                {% else %}
                    from_address as user_address
                {% endif %}
            from {{ ref(model_name) }}
                where raw_date < to_date(sysdate())
                group by contract_address, {% if chain == 'sei' %}coalesce(account_abstraction_sca, from_address){% else %}from_address{% endif %}
                having count(*) >= 2 and sum(gas_usd) > 0.0001
            ),
        contract_data as (
            select
                m.contract_address,
                raw_date::date as date,
                max(name) name,
                max(chain) as chain,
                max(app) as app,
                max(friendly_name) as friendly_name,
                sum(tx_fee) gas,
                sum(gas_usd) gas_usd,
                {% if chain == 'sei' %}
                    count(distinct tx_hash) txns,
                    count(distinct coalesce(m.account_abstraction_sca, m.from_address)) dau,
                {% else %}
                    count(*) txns,
                    count(distinct m.from_address) dau,
                {% endif %}
                count(distinct ru.user_address) real_users,
                max(category) category
            from {{ ref(model_name) }} m
            left join real_users ru
                on {% if chain == 'sei' %}coalesce(m.account_abstraction_sca, m.from_address) = ru.user_address{% else %}m.from_address = ru.user_address{% endif %}
                and m.contract_address = ru.contract_address
            where
                {% if chain == 'sei' %}1=1{% else %}not equal_null(category, 'EOA'){% endif %}
                {% if is_incremental() %}
                    and date >= (select dateadd('day', -3, max(date)) from {{ this }})
                {% endif %}
                and raw_date < to_date(sysdate())
            group by date, m.contract_address
        )
    select
        contract_data.date,
        contract_data.contract_address,
        chain,
        name,
        app,
        friendly_name,
        category,
        gas,
        gas_usd,
        txns,
        dau,
        real_users
    from contract_data
    qualify row_number() over (partition by date, contract_address, chain order by date) = 1
{% endmacro %}
