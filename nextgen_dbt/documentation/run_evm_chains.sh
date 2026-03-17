#!/usr/bin/env bash
#
# EVM Pipeline Bootstrap Runner
#
# Iterates chains through all three unified EVM layers:
#   1. fact_evm_events (_all layer)
#   2. fact_evm_decoded_events (core layer)
#   3. fact_evm_token_transfers (core layer)
#
# Usage:
#   bash documentation/run_evm_chains.sh --dry-run        # Preview commands
#   bash documentation/run_evm_chains.sh                   # Run all groups
#   bash documentation/run_evm_chains.sh --group small     # Run one group
#   bash documentation/run_evm_chains.sh --chain arbitrum  # Run one chain
#
# See documentation/evm_pipeline_bootstrap_guide.md for full context.

set -euo pipefail

# ============================================================================
# CONFIGURATION — Edit these to match your needs
# ============================================================================

# Run groups: organize chains by data volume.
# Each chain should appear in exactly one group.
LARGE_CHAINS=("ethereum")
MEDIUM_CHAINS=("polygon" "bsc" "arbitrum" "base" "optimism" "avalanche")
SMALL_CHAINS=(
    "abstract" "berachain" "celo" "codex" "hyperevm" "ink"
    "kaia" "linea" "monad" "plasma" "plume" "sei"
    "soneium" "sonic" "story" "tempo" "tron" "unichain"
    "worldchain" "zksync"
)

# Per-group warehouse overrides.
# Empty string = use default dynamic warehouse sizing.
LARGE_WAREHOUSE="NEXTGEN_EVM_3XL"
MEDIUM_WAREHOUSE=""
SMALL_WAREHOUSE=""

# Layers to run, in order. Each entry is: "model_selector|log_suffix"
LAYERS=(
    "fact_evm_events|evm_facts"
    "fact_evm_decoded_events|decoded_events"
    "fact_evm_token_transfers|token_transfers"
)

# ============================================================================
# INTERNALS — No need to edit below here
# ============================================================================

DRY_RUN=false
FILTER_GROUP=""
FILTER_CHAIN=""
LOG_DIR=""
PASS_COUNT=0
FAIL_COUNT=0
SKIP_COUNT=0
RESULTS=()

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Options:
  --dry-run           Print dbt commands without executing
  --group GROUP       Run only one group: large, medium, or small
  --chain CHAIN       Run only a specific chain (from any group)
  -h, --help          Show this help

EOF
    exit 0
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)   DRY_RUN=true; shift ;;
        --group)     FILTER_GROUP="$2"; shift 2 ;;
        --chain)     FILTER_CHAIN="$2"; shift 2 ;;
        -h|--help)   usage ;;
        *)           echo "Unknown option: $1"; usage ;;
    esac
done

# Validate --group value
if [[ -n "$FILTER_GROUP" ]] && [[ "$FILTER_GROUP" != "large" && "$FILTER_GROUP" != "medium" && "$FILTER_GROUP" != "small" ]]; then
    echo "ERROR: --group must be one of: large, medium, small"
    exit 1
fi

# Set up logging
setup_logging() {
    if [[ "$DRY_RUN" == true ]]; then
        return
    fi
    TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
    LOG_DIR="documentation/logs/${TIMESTAMP}"
    mkdir -p "$LOG_DIR"
    echo "Logs: $LOG_DIR"
}

# Build the --vars JSON for a given chain and layer
build_vars_json() {
    local chain="$1"
    local model="$2"
    local warehouse="$3"

    local vars=""

    if [[ "$model" == "fact_evm_events" ]]; then
        # _all layer: needs both only_run_chains and fully_backfill_chains
        if [[ -n "$warehouse" ]]; then
            vars="{\"only_run_chains\": [\"${chain}\"], \"fully_backfill_chains\": [\"${chain}\"], \"override_warehouse\": \"${warehouse}\"}"
        else
            vars="{\"only_run_chains\": [\"${chain}\"], \"fully_backfill_chains\": [\"${chain}\"]}"
        fi
    else
        # Core layers: only fully_backfill_chains (detect_new_chains handles the rest)
        if [[ -n "$warehouse" ]]; then
            vars="{\"fully_backfill_chains\": [\"${chain}\"], \"override_warehouse\": \"${warehouse}\"}"
        else
            vars="{\"fully_backfill_chains\": [\"${chain}\"]}"
        fi
    fi

    echo "$vars"
}

# Run a single dbt command for one chain + one layer
run_layer() {
    local chain="$1"
    local model="$2"
    local log_suffix="$3"
    local warehouse="$4"

    local vars
    vars=$(build_vars_json "$chain" "$model" "$warehouse")
    local cmd="dbt run --select ${model} --vars '${vars}'"

    if [[ "$DRY_RUN" == true ]]; then
        echo "  [DRY RUN] $cmd"
        return 0
    fi

    local log_file="${LOG_DIR}/${chain}_${log_suffix}.log"
    echo "  Running: ${model} ..."

    local start_time
    start_time=$(date +%s)

    # Run dbt and capture exit code
    if dbt run --select "$model" --vars "$vars" > "$log_file" 2>&1; then
        local end_time
        end_time=$(date +%s)
        local duration=$(( end_time - start_time ))
        echo "  PASS: ${model} (${duration}s)"
        return 0
    else
        local end_time
        end_time=$(date +%s)
        local duration=$(( end_time - start_time ))
        echo "  FAIL: ${model} (${duration}s) — see ${log_file}"
        return 1
    fi
}

# Process a single chain through all layers
process_chain() {
    local chain="$1"
    local warehouse="$2"

    echo ""
    echo "=== ${chain} ==="

    for layer_entry in "${LAYERS[@]}"; do
        local model="${layer_entry%%|*}"
        local log_suffix="${layer_entry##*|}"

        if ! run_layer "$chain" "$model" "$log_suffix" "$warehouse"; then
            echo "  Skipping remaining layers for ${chain}"
            RESULTS+=("FAIL: ${chain} (failed at ${model})")
            ((FAIL_COUNT++)) || true
            return 1
        fi
    done

    RESULTS+=("PASS: ${chain}")
    ((PASS_COUNT++)) || true
    return 0
}

# Process a group of chains
process_group() {
    local group_name="$1"
    local warehouse="$2"
    shift 2
    local chains=("$@")

    if [[ ${#chains[@]} -eq 0 ]]; then
        return
    fi

    echo ""
    echo "================================================================"
    echo "GROUP: ${group_name} (${#chains[@]} chains)"
    if [[ -n "$warehouse" ]]; then
        echo "WAREHOUSE OVERRIDE: ${warehouse}"
    else
        echo "WAREHOUSE: default dynamic sizing"
    fi
    echo "================================================================"

    for chain in "${chains[@]}"; do
        # If filtering to a specific chain, skip others
        if [[ -n "$FILTER_CHAIN" && "$chain" != "$FILTER_CHAIN" ]]; then
            continue
        fi
        process_chain "$chain" "$warehouse" || true
    done
}

# Print summary
print_summary() {
    echo ""
    echo "================================================================"
    echo "SUMMARY"
    echo "================================================================"

    if [[ "$DRY_RUN" == true ]]; then
        echo "(dry run — no commands were executed)"
        return
    fi

    for result in "${RESULTS[@]}"; do
        echo "  $result"
    done

    echo ""
    echo "Total: $((PASS_COUNT + FAIL_COUNT)) chains — ${PASS_COUNT} passed, ${FAIL_COUNT} failed"

    if [[ -n "$LOG_DIR" ]]; then
        # Write summary to log file
        {
            echo "EVM Bootstrap Summary — $(date)"
            echo ""
            for result in "${RESULTS[@]}"; do
                echo "  $result"
            done
            echo ""
            echo "Total: $((PASS_COUNT + FAIL_COUNT)) chains — ${PASS_COUNT} passed, ${FAIL_COUNT} failed"
        } > "${LOG_DIR}/summary.log"

        echo "Logs: ${LOG_DIR}/"
    fi
}

# ============================================================================
# MAIN
# ============================================================================

echo "EVM Pipeline Bootstrap Runner"
echo "=============================="

if [[ "$DRY_RUN" == true ]]; then
    echo "MODE: dry-run (commands will be printed, not executed)"
fi

if [[ -n "$FILTER_CHAIN" ]]; then
    echo "FILTER: chain=${FILTER_CHAIN}"
elif [[ -n "$FILTER_GROUP" ]]; then
    echo "FILTER: group=${FILTER_GROUP}"
fi

setup_logging

# Run groups based on filter
if [[ -z "$FILTER_GROUP" || "$FILTER_GROUP" == "large" ]]; then
    process_group "large" "$LARGE_WAREHOUSE" "${LARGE_CHAINS[@]}"
fi

if [[ -z "$FILTER_GROUP" || "$FILTER_GROUP" == "medium" ]]; then
    process_group "medium" "$MEDIUM_WAREHOUSE" "${MEDIUM_CHAINS[@]}"
fi

if [[ -z "$FILTER_GROUP" || "$FILTER_GROUP" == "small" ]]; then
    process_group "small" "$SMALL_WAREHOUSE" "${SMALL_CHAINS[@]}"
fi

print_summary
