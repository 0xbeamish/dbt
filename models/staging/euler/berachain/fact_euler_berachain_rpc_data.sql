{{ 
    config(
        snowflake_warehouse="EULER",
        materialized="table"
    ) 
}}

{{ flatten_euler_rpc_data_with_metrics('berachain') }}
