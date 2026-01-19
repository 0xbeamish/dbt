{{
    config(
        materialized="incremental",
        unique_key=["date", "address", "contract_address"],
        incremental_strategy="merge",
        snowflake_warehouse="NADO"
    )
}}

-- Calculate daily balance timeseries for Nado Clearinghouse address
-- One entry per date-token combination showing the balance at end of each day

with
    -- Get the Nado Clearinghouse address from the labeling pipeline
    target_address as (
        select address
        from {{ ref("dim_global_labeled_addresses") }}
        where artemis_application_id = 'nado'
          and type = 'spot_pool'
    )

    -- Get all token transfers involving this address (both credits and debits)
    , token_flows as (
        select
            to_date(block_timestamp) as date,
            contract_address,
            to_address as address,
            amount_native as flow
        from {{ ref("fact_ink_token_transfers") }}
        where to_address in (select address from target_address)
          and to_address <> lower('0x0000000000000000000000000000000000000000')
        {% if is_incremental() %}
          and to_date(block_timestamp) >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}

        union all

        select
            to_date(block_timestamp) as date,
            contract_address,
            from_address as address,
            amount_native * -1 as flow
        from {{ ref("fact_ink_token_transfers") }}
        where from_address in (select address from target_address)
          and from_address <> lower('0x0000000000000000000000000000000000000000')
        {% if is_incremental() %}
          and to_date(block_timestamp) >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
    )

    -- Aggregate daily flows per token
    , daily_flows as (
        select
            date,
            address,
            contract_address,
            sum(flow) as daily_flow
        from token_flows
        group by date, address, contract_address
    )

    -- Get historical balances for incremental runs
    {% if is_incremental() %}
    , historical_balances as (
        select
            date,
            address,
            contract_address,
            daily_flow,
            balance
        from {{ this }}
        where date < (select min(date) from daily_flows)
    )

    -- Get the last historical balance per contract/address
    , last_historical_balance as (
        select
            address,
            contract_address,
            balance as last_balance
        from (
            select
                address,
                contract_address,
                balance,
                row_number() over (partition by contract_address, address order by date desc) as rn
            from historical_balances
        ) ranked
        where rn = 1
    )
    {% endif %}

    -- Create date spine for each token to fill gaps
    , date_token_spine as (
        select distinct
            d.date,
            df.address,
            df.contract_address
        from daily_flows df
        cross join (
            select distinct date
            from daily_flows
        ) d
        where d.date >= (select min(date) from daily_flows where df.contract_address = daily_flows.contract_address)
          and d.date <= current_date()
    )

-- Calculate cumulative balance over time
, new_balances as (
    select
        dts.date,
        dts.address,
        dts.contract_address,
        coalesce(df.daily_flow, 0) as daily_flow,
        {% if is_incremental() %}
        coalesce(lhb.last_balance, 0) +
        {% endif %}
        sum(coalesce(df.daily_flow, 0)) over (
            partition by dts.contract_address, dts.address
            order by dts.date
            rows between unbounded preceding and current row
        ) as balance
    from date_token_spine dts
    left join daily_flows df
        on dts.date = df.date
        and dts.address = df.address
        and dts.contract_address = df.contract_address
    {% if is_incremental() %}
    left join last_historical_balance lhb
        on dts.contract_address = lhb.contract_address
        and dts.address = lhb.address
    {% endif %}
)

select * from new_balances
{% if is_incremental() %}
union all
select * from historical_balances
{% endif %}
order by contract_address, date
