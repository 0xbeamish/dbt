-- Hex string -> decimal string (arbitrary size, exact)
create or replace function PC_DBT_DB.PROD.HEX_TO_DEC_STR(hex varchar)
returns string
language javascript
as $$
  const hex = arguments[0];
  if (hex === null) return null;
  let s = hex.trim().replace(/^0x/i,'').replace(/^0+/, '');
  if (s.length === 0) return '0';
  return (BigInt('0x' + s)).toString(10);
$$;

-- VARBINARY -> decimal string
create or replace function PC_DBT_DB.PROD.VARBINARY_TO_UINT256(b binary)
returns string
as
$$
  select PC_DBT_DB.PROD.HEX_TO_DEC_STR(TO_VARCHAR(b, 'hex'))
$$;

;
grant usage
on function pc_dbt_db.prod.varbinary_to_uint256(binary)
to role pc_dbt_role
;