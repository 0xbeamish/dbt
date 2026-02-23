{{ config(
    enabled=false
) }}

-- DEPRECATED: Silver layer has been eliminated for this model
-- Transactions skip Silver - Gold reads directly from Bronze.
select null as deprecated
