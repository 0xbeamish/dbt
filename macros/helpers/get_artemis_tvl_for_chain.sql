{% macro get_artemis_tvl_for_chain(chain) %}
    SELECT 
        date,
        sum(tvl) as chain_tvl
    FROM {{ ref('ez_protocol_datahub_by_chain') }}
    WHERE tvl > 0
    AND chain = '{{ chain }}'
    AND(
        (not contains(sectors, 'liquid_staking')
        AND not contains(sectors, 'liquid_restaking'))
        OR (sectors is null)
    )
    GROUP BY 1
{% endmacro %}