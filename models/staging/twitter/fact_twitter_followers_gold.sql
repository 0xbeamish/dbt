{{ config(materialized="table", snowflake_warehouse='COMMON') }}
select date, twitter_handle, follower_count
from {{ ref("fact_twitter_followers") }}
