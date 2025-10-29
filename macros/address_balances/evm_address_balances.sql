{% macro evm_address_balances(chain) %}
    with
    credit_and_debit as (
        select
            block_timestamp
            , block_number
            , contract_address
            , address
            , credit_raw as flow_raw
            , credit_native as flow_native
        from {{ref("fact_"~chain~"_address_credits")}}
        {% if is_incremental() %}
            where block_timestamp > (select max(block_timestamp) from {{ this }})
        {% endif %}
        union all
        select
            block_timestamp
            , block_number
            , contract_address
            , address
            , debit_raw as flow_raw
            , debit_native as flow_native
        from {{ref("fact_"~chain~"_address_debits")}}
        {% if is_incremental() %}
            where block_timestamp > (select max(block_timestamp) from {{ this }})
        {% endif %}
    )
    , credit_and_debit_and_latest_balances as (
        select
            block_timestamp
            , block_number
            , contract_address
            , address
            , flow_raw
            , flow_native
        from credit_and_debit
        {% if is_incremental() %}
            union all
            select
                max(this.block_timestamp) as block_timestamp
                , max(this.block_number) as block_number
                , this.contract_address
                , this.address
                , max_by(this.balance_raw, this.block_timestamp) as flow_raw
                , max_by(this.balance_native, this.block_timestamp) as flow_native
            from {{ this }} as this
            -- only need to get balances for addresses that have had a credit or debit
            where exists (
                select 1
                from credit_and_debit cd 
                where cd.address = this.address
            )
            group by this.address, this.contract_address
        {% endif %}
    )
    select
        block_timestamp
        , block_number
        , contract_address
        , address
        , sum(flow_raw) over (
            partition by contract_address, address order by block_number
        ) as balance_raw
        , sum(flow_native) over (
            partition by contract_address, address order by block_number
        ) as balance_native
        , left(address, 5) as address_prefix
    from credit_and_debit_and_latest_balances
{% endmacro %}