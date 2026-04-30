{{
    config(
        materialized="table",
        snowflake_warehouse='TRON'
    )
}}
{{ labeled_flipside_contracts("polygon", "polygon") }}