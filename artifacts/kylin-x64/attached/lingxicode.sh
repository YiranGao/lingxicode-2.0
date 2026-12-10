#!/bin/bash
# ========================================
# LingxiCode Offline Launcher (Linux)
# ========================================

SCRIPT_DIR=$(cd $(dirname $0) && pwd)
export OPENCODE_CONFIG_DIR=$SCRIPT_DIR/config
export OPENCODE_PARSERS_DIR=$SCRIPT_DIR/parsers
export OPENCODE_DISABLE_AUTOUPDATE=true
export OPENCODE_DISABLE_MODELS_FETCH=true
export OPENCODE_DISABLE_FREE_MODELS=1
# Offline switch: block npm from fetching dependencies from remote registries.
# Set NPM_CONFIG_OFFLINE=false before launching to allow network access.
export NPM_CONFIG_FETCH_RETRIES=0
export NPM_CONFIG_OFFLINE="${NPM_CONFIG_OFFLINE:-true}"
export NPM_CONFIG_AUDIT="${NPM_CONFIG_AUDIT:-false}"
export PATH=$SCRIPT_DIR/bin:$PATH

# export ENTERPRISE_API_KEY=sk-your-key-here

exec $SCRIPT_DIR/bin/opencode "$@"
