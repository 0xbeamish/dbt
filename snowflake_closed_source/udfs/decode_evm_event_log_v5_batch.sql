-- Batch variant of the EVM event log decoder UDF that is a vectorized option
-- https://docs.snowflake.com/en/developer-guide/udf/python/udf-python-batch#dataframe-encoding
create or replace function decode_evm_event_log_v5_batch(event_abi variant, data string, topics variant)
returns variant
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
handler='main'
ARTIFACT_REPOSITORY = snowflake.snowpark.pypi_shared_repository
PACKAGES = (
    'eth-abi',
    'eth-typing',
    'eth-utils',
    'pandas'
)
AS $$

import pandas as pd
from _snowflake import vectorized
from functools import lru_cache

from eth_abi.codec import ABICodec
from eth_abi.registry import registry
from eth_typing import ABIEvent
from eth_utils.abi import get_abi_input_names
import itertools
import json
import re

# Create codec once at module level
CODEC = ABICodec(registry)

# Pre-compiled regex patterns for type matching (optimization #3)
UINT_INT_PATTERN = re.compile(r'^u?int\d*$')
FIXED_PATTERN = re.compile(r'^u?fixed\d*x\d*$')

def _clean_data(obj):
    """Enhanced cleaning with support for complex types"""
    if isinstance(obj, bytes):
        return "0x" + obj.hex()
    elif isinstance(obj, dict):
        return {k: _clean_data(v) for k, v in obj.items()}
    elif isinstance(obj, (list, tuple)):
        return [_clean_data(v) for v in obj]
    elif hasattr(obj, '__dict__'):
        # Handle custom objects by converting to dict
        return _clean_data(obj.__dict__)
    else:
        return obj

def _log_entry_data_to_bytes(data):
    """Enhanced conversion with validation"""
    if data is None or data == '':
        return b''
    if isinstance(data, str):
        if data.startswith('0x'):
            hex_data = data[2:]
        else:
            hex_data = data
        # Ensure even length
        if len(hex_data) % 2 != 0:
            hex_data = '0' + hex_data
        try:
            return bytes.fromhex(hex_data)
        except ValueError:
            return b''
    return data

def _normalize_event_input_types(inputs):
    """Enhanced type normalization for complex types"""
    normalized = []
    for inp in inputs:
        input_type = inp['type']

        # Handle tuple types (structs)
        if input_type.startswith('tuple'):
            # Keep tuple definition as-is for proper decoding
            normalized.append(inp)
        # Handle array types
        elif '[' in input_type and ']' in input_type:
            normalized.append(inp)
        # Handle bytes types
        elif input_type.startswith('bytes'):
            normalized.append(inp)
        # Handle string type
        elif input_type == 'string':
            normalized.append(inp)
        # Handle address type
        elif input_type == 'address':
            normalized.append(inp)
        # Handle uint/int types
        elif UINT_INT_PATTERN.match(input_type):
            normalized.append(inp)
        # Handle bool type
        elif input_type == 'bool':
            normalized.append(inp)
        # Handle fixed point types
        elif FIXED_PATTERN.match(input_type):
            normalized.append(inp)
        else:
            # Keep original for unknown types
            normalized.append(inp)

    return normalized

def _get_event_abi_types_for_decoding(inputs):
    """Extract types with support for complex nested structures"""
    types = []
    for inp in inputs:
        input_type = inp['type']

        # Handle tuple types - need to build proper tuple type string
        if input_type.startswith('tuple'):
            if 'components' in inp:
                component_types = []
                for component in inp['components']:
                    component_types.append(component['type'])

                # Build tuple type string
                tuple_type = f"({','.join(component_types)})"

                # Handle arrays of tuples
                if input_type.endswith('[]'):
                    tuple_type += '[]'
                elif '[' in input_type:
                    # Handle fixed-size arrays
                    array_part = input_type[input_type.find('['):]
                    tuple_type += array_part

                types.append(tuple_type)
            else:
                # Fallback if no components defined
                types.append(input_type)
        else:
            types.append(input_type)

    return types

def _get_indexed_inputs(event_abi):
    """Get indexed inputs with validation"""
    if 'inputs' not in event_abi:
        return []
    return [inp for inp in event_abi['inputs'] if inp.get('indexed', False)]

def _get_non_indexed_inputs(event_abi):
    """Get non-indexed inputs with validation"""
    if 'inputs' not in event_abi:
        return []
    return [inp for inp in event_abi['inputs'] if not inp.get('indexed', False)]

def _named_tree(inputs, data):
    """Create named tree with support for complex nested structures"""
    if not inputs or not data:
        return {}

    result = {}
    for i, inp in enumerate(inputs):
        if i >= len(data):
            break

        name = inp.get('name', f'param_{i}')
        value = data[i]

        # Handle tuple types (structs)
        if inp['type'].startswith('tuple') and 'components' in inp:
            if isinstance(value, (list, tuple)):
                # Recursively process tuple components
                struct_data = {}
                for j, component in enumerate(inp['components']):
                    if j < len(value):
                        comp_name = component.get('name', f'field_{j}')
                        struct_data[comp_name] = _clean_data(value[j])
                result[name] = struct_data
            else:
                result[name] = _clean_data(value)
        else:
            result[name] = _clean_data(value)

    return result

@lru_cache(maxsize=1000)
def _get_cached_abi_info(abi_json_str):
    """Cache expensive ABI parsing/normalization (optimization #2).

    Returns tuple of:
    - normalized_indexed: list of normalized indexed inputs
    - normalized_non_indexed: list of normalized non-indexed inputs
    - log_topic_types: list of types for indexed params
    - log_data_types: list of types for non-indexed params
    - log_topic_names: list of names for indexed params
    - log_data_names: list of names for non-indexed params
    """
    event_abi = json.loads(abi_json_str)

    indexed_inputs = _get_indexed_inputs(event_abi)
    non_indexed_inputs = _get_non_indexed_inputs(event_abi)

    normalized_indexed = _normalize_event_input_types(indexed_inputs)
    normalized_non_indexed = _normalize_event_input_types(non_indexed_inputs)

    log_topic_types = _get_event_abi_types_for_decoding(normalized_indexed)
    log_data_types = _get_event_abi_types_for_decoding(normalized_non_indexed)

    log_topic_names = tuple(inp.get('name', f'indexed_param_{i}') for i, inp in enumerate(indexed_inputs))
    log_data_names = tuple(inp.get('name', f'param_{i}') for i, inp in enumerate(non_indexed_inputs))

    # Convert to tuples for hashability in cache
    return (
        normalized_indexed,
        normalized_non_indexed,
        tuple(log_topic_types),
        tuple(log_data_types),
        log_topic_names,
        log_data_names
    )

def compute(event_abi, data, topics):
    try:
        # Validate inputs
        if not event_abi or not isinstance(event_abi, dict):
            return {"exception": "invalid_event_abi"}, False

        if not topics or not isinstance(topics, (list, tuple)):
            return {"exception": "invalid_topics"}, False

        if data is None:
            data = '0x'

        # Convert topics to list if needed and validate
        topic_list = list(topics)
        if len(topic_list) == 0:
            return {"exception": "no_topics"}, False

        # Skip event signature (first topic) and get parameter topics
        log_topics = topic_list[1:] if len(topic_list) > 1 else []

        # Use cached ABI info (optimization #2)
        try:
            abi_json_str = json.dumps(event_abi, sort_keys=True)
            (
                normalized_indexed,
                normalized_non_indexed,
                log_topic_types,
                log_data_types,
                log_topic_names,
                log_data_names
            ) = _get_cached_abi_info(abi_json_str)
        except Exception:
            # Fallback to non-cached path if serialization fails
            indexed_inputs = _get_indexed_inputs(event_abi)
            non_indexed_inputs = _get_non_indexed_inputs(event_abi)
            normalized_indexed = _normalize_event_input_types(indexed_inputs)
            normalized_non_indexed = _normalize_event_input_types(non_indexed_inputs)
            log_topic_types = tuple(_get_event_abi_types_for_decoding(normalized_indexed))
            log_data_types = tuple(_get_event_abi_types_for_decoding(normalized_non_indexed))
            log_topic_names = tuple(inp.get('name', f'indexed_param_{i}') for i, inp in enumerate(indexed_inputs))
            log_data_names = tuple(inp.get('name', f'param_{i}') for i, inp in enumerate(non_indexed_inputs))

        # Validate topic count matches indexed inputs
        if len(log_topics) != len(log_topic_names):
            return {
                "exception": "topic_count_mismatch",
                "expected": len(log_topic_names),
                "got": len(log_topics),
                "indexed_inputs": list(log_topic_names)
            }, False

        # Convert topics to bytes
        log_topics_bytes = []
        for topic in log_topics:
            topic_bytes = _log_entry_data_to_bytes(topic)
            if topic_bytes is None:
                return {"exception": "invalid_topic_format", "topic": topic}, False
            log_topics_bytes.append(topic_bytes)

        # Convert data to bytes
        log_data_bytes = _log_entry_data_to_bytes(data)
        if log_data_bytes is None:
            return {"exception": "invalid_data_format", "data": data}, False

        # Check for duplicate names
        duplicate_names = set(log_topic_names) & set(log_data_names)
        if duplicate_names:
            return {
                "exception": "duplicate_parameter_names",
                "duplicates": list(duplicate_names)
            }, False

        # Decode topics (indexed parameters)
        decoded_topic_data = []
        for i, (topic_type, topic_bytes) in enumerate(zip(log_topic_types, log_topics_bytes)):
            try:
                decoded_value = CODEC.decode([topic_type], topic_bytes)[0]
                decoded_topic_data.append(decoded_value)
            except Exception as e:
                return {
                    "exception": "topic_decode_error",
                    "topic_index": i,
                    "topic_type": topic_type,
                    "error": str(e)[:100]
                }, False

        # Decode data (non-indexed parameters)
        decoded_log_data = []
        if log_data_types:
            try:
                decoded_log_data = CODEC.decode(log_data_types, log_data_bytes)
            except Exception as e:
                return {
                    "exception": "data_decode_error",
                    "data_types": log_data_types,
                    "error": str(e)[:100]
                }, False

        # Create named tree for non-indexed data (handles complex structures)
        named_log_data = _named_tree(normalized_non_indexed, decoded_log_data)

        # Combine indexed and non-indexed data
        event_args = {}

        # Add indexed data
        for name, value in zip(log_topic_names, decoded_topic_data):
            event_args[name] = _clean_data(value)

        # Add non-indexed data (already processed by _named_tree)
        event_args.update(named_log_data)

        return event_args, True

    except Exception as e:
        return {
            "exception": type(e).__name__.lower(),
            "message": str(e)[:200],
            "event_name": event_abi.get("name", "unknown") if isinstance(event_abi, dict) else "invalid_abi"
        }, False

@vectorized(input=pd.DataFrame)
def main(df: pd.DataFrame):
    # Use list comprehension instead of df.apply(axis=1) for better performance (optimization #1)
    results = [compute(abi, data, topics) for abi, data, topics in zip(df[0], df[1], df[2])]
    return pd.Series(results)

$$;
