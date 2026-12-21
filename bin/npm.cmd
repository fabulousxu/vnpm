@echo off
setlocal
set "NODE_EXE=%~dp0node.exe"
if not exist "%NODE_EXE%" set "NODE_EXE=node"
set "VNPM_SHIM=%~dp0npm-shim.js"
if not exist "%VNPM_SHIM%" set "VNPM_SHIM=%~dp0node_modules\vnpm\bin\npm-shim.js"
"%NODE_EXE%" "%VNPM_SHIM%" npm %*
exit /b %errorlevel%
