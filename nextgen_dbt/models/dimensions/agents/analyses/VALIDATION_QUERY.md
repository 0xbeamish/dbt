```sql
SELECT new.*, legacy.*
FROM GOLD.DIMENSIONS.dim_chain_contract_addresses new
FULL OUTER JOIN pc_dbt_db.prod.dim_coingecko_token_map legacy
ON new.coingecko_token_id = legacy.coingecko_token_id
AND new.chain = legacy.chain
AND new.decimals = legacy.decimals
and new.symbol = legacy.symbol
WHERE new.coingecko_token_id is null or legacy.coingecko_token_id is null
or new.chain is null or legacy.chain is null or new.decimals is null or legacy.decimals is null
or new.symbol is null or legacy.symbol is null;
```