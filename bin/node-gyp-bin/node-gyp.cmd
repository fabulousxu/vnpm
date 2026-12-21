@echo off
setlocal
if defined npm_config_node_gyp (
  node "%npm_config_node_gyp%" %*
) else (
  node "%~dp0\..\..\node_modules\node-gyp\bin\node-gyp.js" %*
)
exit /b %errorlevel%
