{% macro euler_borrow_and_lending_metrics(chain) %}
    with
    -- constants --
    constants as (
        select
            31557600::float as seconds_per_year, -- 365.2425 * 86400
            1e27::float     as rate_scale,       -- Euler per-second rate scale
            1e4::float      as config_scale      -- fee scale (bps-like)
    )
    , vaults as (
        select
            block_timestamp::date as date
            , block_timestamp
            , vault_address
            , asset_address
            , accumulated_fees as fee_amount_cumulative_raw
            , price
            , decimals
            , symbol
            , case 
                when accumulated_fees = 0 then 0 
                else accumulated_fees::float - lag(accumulated_fees::float) ignore nulls over (partition by vault_address order by block_timestamp) 
            end as fee_amount_raw
            , cash as available_amount_cumulative_raw
            , case 
                when cash = 0 then 0 
                else cash::float - lag(cash::float) ignore nulls over (partition by vault_address order by block_timestamp) 
            end as available_amount_raw
            , interest_accumulator as interest_amount_cumulative_raw
            , case 
                when interest_accumulator = 0 then 0 
                else interest_accumulator::float - lag(interest_accumulator::float) ignore nulls over (partition by vault_address order by block_timestamp) 
            end as interest_amount_raw
            , total_borrows as borrow_amount_cumulative_raw
            , case 
                when total_borrows = 0 then 0 
                else total_borrows::float - lag(total_borrows::float) ignore nulls over (partition by vault_address order by block_timestamp) 
            end as borrow_amount_raw
            , total_shares as lp_amount_cumulative_raw
            , case 
                when total_shares = 0 then 0 
                else total_shares::float - lag(total_shares::float) ignore nulls over (partition by vault_address order by block_timestamp) 
            end as lp_amount_raw
            , interest_rate / (select rate_scale from constants) as borrow_spy
        from {{ ref("fact_euler_" ~ chain ~ "_event_VaultStatus") }}
        order by block_timestamp, transaction_hash, event_index
    )
    , date_spine as (
        select
            date
        from {{ ref("dim_date_spine") }}
        where date < to_date(sysdate()) and date >= (select min(date) from vaults)
    )
    , unique_vaults as (
        select distinct
            vault_address
            , asset_address
            , max(decimals) as decimals
            , max(lower(symbol)) as symbol
        from vaults
        group by vault_address, asset_address
    )
    , dates_and_vaults as (
        select 
            d.date
            , v.vault_address
            , v.asset_address
            , v.decimals
            , v.symbol
        from date_spine d
        cross join unique_vaults v
    )
    , vault_data as (
        select
            date
            , vault_address
            , asset_address
            , max_by(price, block_timestamp) as price
            , decimals
            , lower(symbol) as symbol

            -- Daily (native)
            , sum(coalesce(fee_amount_raw, 0) / power(10, decimals)) as fee_amount_native
            , sum(coalesce(available_amount_raw, 0) / power(10, decimals)) as available_amount_native
            , sum(
                  coalesce(available_amount_raw, 0) / power(10, decimals)
                + coalesce(borrow_amount_raw, 0) / power(10, decimals)
              ) as supplied_amount_native
            , sum(coalesce(interest_amount_raw, 0) / power(10, 27)) as interest_amount_native
            , sum(coalesce(borrow_amount_raw, 0) / power(10, decimals))as borrow_amount_native
            , sum(coalesce(lp_amount_raw, 0) / power(10, decimals)) as lp_amount_native

            -- Daily (USD)
            , max(price) * sum(coalesce(fee_amount_raw, 0) / power(10, decimals)) as fee_amount
            , max(price) * sum(coalesce(available_amount_raw, 0) / power(10, decimals)) as available_amount
            , max(price) * sum(
                  coalesce(available_amount_raw, 0) / power(10, decimals)
                + coalesce(borrow_amount_raw, 0) / power(10, decimals)
              ) as supplied_amount
            , max(price) * sum(coalesce(interest_amount_raw, 0) / power(10, 27)) as interest_amount
            , max(price) * sum(coalesce(borrow_amount_raw, 0) / power(10, decimals)) as borrow_amount
            , max(price) * sum(coalesce(lp_amount_raw, 0) / power(10, decimals)) as lp_amount

            -- Cumulative snapshots (native): EOD value via MAX_BY
            , max_by(fee_amount_cumulative_raw / power(10, decimals), block_timestamp) as fee_amount_cumulative_native
            , max_by(available_amount_cumulative_raw / power(10, decimals), block_timestamp) as available_amount_cumulative_native
            , max_by(interest_amount_cumulative_raw / power(10, 27), block_timestamp) as interest_amount_cumulative_native
            , max_by(borrow_amount_cumulative_raw / power(10, decimals), block_timestamp) as borrow_amount_cumulative_native
            , max_by(lp_amount_cumulative_raw / power(10, decimals), block_timestamp) as lp_amount_cumulative_native
            , max_by( (available_amount_cumulative_raw / power(10, decimals))
                    + (borrow_amount_cumulative_raw / power(10, decimals)), block_timestamp) as supplied_amount_cumulative_native
            , max_by((fee_amount_cumulative_raw      / power(10, decimals)) * price, block_timestamp) as fee_amount_cumulative
            , max_by((available_amount_cumulative_raw/ power(10, decimals)) * price, block_timestamp) as available_amount_cumulative
            , max_by((interest_amount_cumulative_raw / power(10, 27))      * price, block_timestamp) as interest_amount_cumulative
            , max_by((borrow_amount_cumulative_raw   / power(10, decimals)) * price, block_timestamp) as borrow_amount_cumulative
            , max_by((lp_amount_cumulative_raw       / power(10, decimals)) * price, block_timestamp) as lp_amount_cumulative
            , max_by(((available_amount_cumulative_raw/ power(10, decimals))
                + (borrow_amount_cumulative_raw   / power(10, decimals))) * price, block_timestamp) as supplied_amount_cumulative
            , max_by(borrow_spy, block_timestamp) as borrow_spy
        from vaults
        group by date, vault_address, asset_address, decimals, lower(symbol)
    )
     , filled_vault_data as (
        select
            d.date
            , coalesce(v.vault_address, d.vault_address) as vault_address
            , coalesce(v.asset_address, d.asset_address) as asset_address
            , coalesce(v.price, last_value(v.price ignore nulls) over (
                partition by d.asset_address
                order by d.date
                rows between unbounded preceding and current row
            )) as price
            , coalesce(v.decimals, d.decimals) as decimals
            , coalesce(v.symbol, d.symbol) as symbol
            -- Daily metrics (not filled)
            , v.fee_amount_native
            , v.available_amount_native
            , v.supplied_amount_native
            , v.interest_amount_native
            , v.borrow_amount_native
            , v.lp_amount_native
            , v.fee_amount
            , v.available_amount
            , v.supplied_amount
            , v.interest_amount
            , v.borrow_amount
            , v.lp_amount
            -- Cumulative metrics (forward filled)
            , last_value(v.fee_amount_cumulative_native ignore nulls) over (
                partition by d.vault_address
                order by d.date
                rows between unbounded preceding and current row
            ) as fee_amount_cumulative_native
            , last_value(v.available_amount_cumulative_native ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as available_amount_cumulative_native
            , last_value(v.supplied_amount_cumulative_native ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as supplied_amount_cumulative_native
            , last_value(v.interest_amount_cumulative_native ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as interest_amount_cumulative_native
            , last_value(v.borrow_amount_cumulative_native ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as borrow_amount_cumulative_native
            , last_value(v.lp_amount_cumulative_native ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as lp_amount_cumulative_native
            , last_value(v.fee_amount_cumulative ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as fee_amount_cumulative
            , last_value(v.available_amount_cumulative ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as available_amount_cumulative
            , last_value(v.supplied_amount_cumulative ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as supplied_amount_cumulative
            , last_value(v.interest_amount_cumulative ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as interest_amount_cumulative
            , last_value(v.borrow_amount_cumulative ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as borrow_amount_cumulative
            , last_value(v.lp_amount_cumulative ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as lp_amount_cumulative
            , last_value(v.borrow_spy ignore nulls) over (
                partition by d.vault_address 
                order by d.date
                rows between unbounded preceding and current row
            ) as borrow_spy
        from dates_and_vaults d
        left join vault_data v 
            on d.date = v.date 
            and d.vault_address = v.vault_address
            and d.asset_address = v.asset_address
    )
    , joined_labels as (
        select
            date
            , vault_name
            , vault_address
            , asset_address
            , price
            , decimals
            , symbol
            , fee_amount_native
            , available_amount_native
            , supplied_amount_native
            , interest_amount_native
            , borrow_amount_native
            , lp_amount_native
            , fee_amount
            , available_amount
            , supplied_amount
            , interest_amount
            , borrow_amount
            , lp_amount
            , fee_amount_cumulative_native
            , available_amount_cumulative_native
            , supplied_amount_cumulative_native
            , interest_amount_cumulative_native
            , borrow_amount_cumulative_native
            , lp_amount_cumulative_native
            , fee_amount_cumulative
            , available_amount_cumulative
            , supplied_amount_cumulative
            , interest_amount_cumulative
            , borrow_amount_cumulative
            , lp_amount_cumulative
            , borrow_spy
        from filled_vault_data
        left join {{ ref("fact_euler_labels") }} labels using(vault_address)
    )
    select
        date
        , '{{chain}}' as chain
        , vault_name
        , vault_address
        , asset_address
        , price
        , decimals
        , symbol
        , fee_amount_native
        , available_amount_native
        , supplied_amount_native
        , interest_amount_native
        , borrow_amount_native
        , lp_amount_native
        , fee_amount
        , available_amount
        , supplied_amount
        , interest_amount
        , borrow_amount
        , lp_amount
        , fee_amount_cumulative
        , available_amount_cumulative
        , supplied_amount_cumulative
        , interest_amount_cumulative
        , borrow_amount_cumulative
        , lp_amount_cumulative
        , (power(1 + borrow_spy, (select seconds_per_year from constants)) - 1) as borrow_apy
        , case
            when (coalesce(available_amount_cumulative_native,0) + coalesce(borrow_amount_cumulative_native,0)) = 0
              then 0::float
            else
              (power(1 + borrow_spy, (select seconds_per_year from constants)) - 1)
              * coalesce(borrow_amount_cumulative_native, 0)
              * (select config_scale from constants)
              / nullif(coalesce(available_amount_cumulative_native,0) + coalesce(borrow_amount_cumulative_native,0), 0)
              / (select config_scale from constants)
          end as supply_apy
    from joined_labels

{% endmacro %}