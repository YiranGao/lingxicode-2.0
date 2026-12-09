@echo off
REM ========================================
REM  LingxiCode Offline Launcher
REM ========================================

set OPENCODE_PARSERS_DIR=%~dp0parsers
set OPENCODE_DISABLE_AUTOUPDATE=true
set OPENCODE_DISABLE_MODELS_FETCH=true
set OPENCODE_DISABLE_FREE_MODELS=1
REM Offline switch: block npm from fetching dependencies from remote registries.
REM Set NPM_CONFIG_OFFLINE=false before launching to allow network access.
if not defined NPM_CONFIG_OFFLINE set "NPM_CONFIG_OFFLINE=true"
if not defined NPM_CONFIG_AUDIT set "NPM_CONFIG_AUDIT=false"
set "NPM_CONFIG_FETCH_RETRIES=0"
set OPENCODE_CONFIG_DIR=%~dp0config
set "PATH=%~dp0bin;%PATH%"

REM Set the API key below, or edit config\opencode.json
REM set ENTERPRISE_API_KEY=sk-your-key-here

"%~dp0bin/opencode.exe" %*
