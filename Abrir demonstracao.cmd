@echo off
setlocal DisableDelayedExpansion
pushd "%~dp0." || exit /b 1
node scripts/abrir-demo.mjs
if errorlevel 1 pause
popd
