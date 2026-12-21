#!/usr/bin/env pwsh
Set-StrictMode -Version Latest
$nodeExe = Join-Path $PSScriptRoot 'node.exe'
if (-not (Test-Path -LiteralPath $nodeExe -PathType Leaf)) {
    $nodeExe = Join-Path $PSScriptRoot 'node'
}
if (-not (Test-Path -LiteralPath $nodeExe -PathType Leaf)) {
    $nodeExe = 'node'
}
$shim = Join-Path $PSScriptRoot 'npm-shim.js'
if (-not (Test-Path -LiteralPath $shim -PathType Leaf)) {
    $shim = Join-Path $PSScriptRoot 'node_modules/vnpm/bin/npm-shim.js'
}
if ($MyInvocation.ExpectingInput) {
    $input | & $nodeExe $shim npx @args
} else {
    & $nodeExe $shim npx @args
}
exit $LASTEXITCODE
