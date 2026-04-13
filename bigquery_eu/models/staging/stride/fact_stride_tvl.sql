with
    tvl_cte as (
        select date(date) as date, sum(amount_usd) as tvl
        from {{ source("STRIDE_NUMIA_ARTEMIS", "artemis_stride_tvl") }}
        group by 1
    )
select date, tvl, coalesce(tvl - lag(tvl) over (order by date asc), 0) as tvl_net_change
from tvl_cte
