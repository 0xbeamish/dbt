create or replace function base_64_to_base_58(base64_string string)
returns string
language python
runtime_version = '3.9'
handler='main'
ARTIFACT_REPOSITORY = snowflake.snowpark.pypi_shared_repository
packages=('base58')
as 
$$
def main(base64_string: str):
    import base64, base58
    hex_event_string = base64.b64decode(base64_string).hex()
    base58_event_string = base58.b58encode(bytes.fromhex(hex_event_string))
    # Convert from bytes to string
    return base58_event_string.decode('utf-8')
$$;
