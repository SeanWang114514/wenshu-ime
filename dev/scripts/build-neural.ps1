<#
.SYNOPSIS
  Builds the wenshu_neural Lua 5.4 module (and its test host) with the MSYS2 MinGW-w64 toolchain.

.DESCRIPTION
  Outputs go to dev\temp\neural\ only. Nothing is installed or copied into the input method, and
  no remote or network operation is performed.

  The module imports the Lua C API from the installed rime.dll. Because no Lua import library is
  shipped, this script reads rime.dll's export table with objdump, writes a .def containing only
  the Lua symbols that are actually imported, and asks dlltool for a COFF import library.

  AVX2: only int8_linear_avx2.cpp is compiled with -mavx2 -mfma. sentence_model.cpp and the Lua
  wrapper are baseline x64 code; sentence_model.cpp picks the AVX2 kernels at run time via
  __builtin_cpu_supports("avx2") && __builtin_cpu_supports("fma") and keeps the scalar fallback.

.PARAMETER RimeDll
  Path to the installed rime.dll whose Lua 5.4 C API is imported. Read only.

.PARAMETER OutDir
  Build output directory. Default: <repo>\dev\temp\neural

.PARAMETER Test
  After a successful build, run the Lua integration tests and the latency benchmark through luahost.exe.

.PARAMETER BenchIterations
  Iterations per benchmark case (default 100).

.PARAMETER ScalarVariant
  Also build wenshu_neural_scalar.dll without MSIME_NEURAL_AVX2 (scalar kernels only) for parity
  testing. Test-only artifact; the shipped module is wenshu_neural.dll.

.PARAMETER Parity
  Implies -ScalarVariant. Dump scores from both builds for a fixed case set and verify that the AVX2
  and scalar kernels agree (relative tolerance 1e-4).

.EXAMPLE
  pwsh -NoProfile -File dev\scripts\build-neural.ps1 -Test

.EXAMPLE
  pwsh -NoProfile -File dev\scripts\build-neural.ps1 -Test -Parity
#>
[CmdletBinding()]
param(
    [string]$RimeDll = 'C:\Program Files\Wenshu\rime.dll',
    [string]$OutDir = '',
    [switch]$Test,
    [int]$BenchIterations = 100,
    [switch]$ScalarVariant,
    [switch]$Parity,
    [string]$ModelSmall = '',
    [string]$ModelDesktop = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$srcDir = Join-Path $repoRoot 'native\neural'
$luaInc = Join-Path $srcDir 'third_party\lua-5.4.9'
if ([string]::IsNullOrWhiteSpace($OutDir)) { $OutDir = Join-Path $repoRoot 'dev\temp\neural' }
if ([string]::IsNullOrWhiteSpace($ModelSmall)) { $ModelSmall = Join-Path $repoRoot 'packaging\assets\neural\sentence-model.safetensors' }
if ([string]::IsNullOrWhiteSpace($ModelDesktop)) { $ModelDesktop = Join-Path $repoRoot 'packaging\assets\neural\sentence-model-desktop.safetensors' }
$OutDir = [System.IO.Path]::GetFullPath($OutDir)
$buildDir = Join-Path $OutDir 'obj'

$mingwBin = 'C:\msys64\mingw64\bin'
$gxx = Join-Path $mingwBin 'g++.exe'
$objdump = Join-Path $mingwBin 'objdump.exe'
$dlltool = Join-Path $mingwBin 'dlltool.exe'
foreach ($tool in @($gxx, $objdump, $dlltool)) {
    if (-not (Test-Path -LiteralPath $tool)) { throw "Required tool not found: $tool" }
}
if (-not (Test-Path -LiteralPath $RimeDll)) { throw "rime.dll not found: $RimeDll" }

New-Item -ItemType Directory -Force -Path $OutDir, $buildDir | Out-Null

function Invoke-Tool {
    param([string]$Exe, [string[]]$Arguments, [switch]$Quiet)
    if (-not $Quiet) { Write-Host ("  > {0} {1}" -f (Split-Path -Leaf $Exe), ($Arguments -join ' ')) }
    $output = & $Exe @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $output | ForEach-Object { Write-Host $_ }
        throw "$(Split-Path -Leaf $Exe) failed with exit code $LASTEXITCODE"
    }
    return $output
}

# ---------------------------------------------------------------------------------------------
# 1. Lua import library from rime.dll's export table
# ---------------------------------------------------------------------------------------------
Write-Host '[1/5] Reading rime.dll export table'
$dump = & $objdump -p $RimeDll
if ($LASTEXITCODE -ne 0) { throw "objdump failed on $RimeDll" }
$exported = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($line in $dump) {
    if ($line -match '^\s*\[\s*\d+\]\s+\+base\[\s*\d+\]\s+[0-9a-fA-F]+\s+(\S+)\s*$') {
        [void]$exported.Add($Matches[1])
    }
}
if ($exported.Count -eq 0) { throw 'No exports parsed from rime.dll' }

# Only the Lua C API symbols the module and the test host import. Macros such as lua_remove,
# lua_insert, lua_pushcfunction and lua_isnil are not symbols and must not be listed here.
$moduleSymbols = @(
    'luaL_error', 'luaL_newmetatable',
    'lua_checkstack', 'lua_createtable', 'lua_gettop', 'lua_newuserdatauv', 'lua_pushboolean',
    'lua_pushcclosure', 'lua_pushinteger', 'lua_pushlstring', 'lua_pushnil', 'lua_pushnumber',
    'lua_pushstring', 'lua_pushvalue', 'lua_rawgeti', 'lua_rawlen', 'lua_rawseti',
    'lua_setfield', 'lua_setmetatable', 'lua_settop', 'lua_tolstring', 'lua_touserdata', 'lua_type'
)
$hostSymbols = @(
    'luaL_loadfilex', 'luaL_newstate', 'luaL_openlibs',
    'lua_close', 'lua_pcallk', 'lua_rawseti', 'lua_setglobal', 'lua_version'
)
$allSymbols = @($moduleSymbols + $hostSymbols | Sort-Object -Unique)
$missing = @($allSymbols | Where-Object { -not $exported.Contains($_) })
if ($missing.Count -gt 0) {
    throw ("rime.dll is missing required Lua exports: {0}" -f ($missing -join ', '))
}
Write-Host ("  rime.dll exports {0} symbols; {1} required Lua 5.4 symbols present" -f $exported.Count, $allSymbols.Count)

$defPath = Join-Path $buildDir 'rime_lua.def'
$defLines = @('LIBRARY rime.dll', 'EXPORTS') + $allSymbols
[System.IO.File]::WriteAllLines($defPath, $defLines, [System.Text.Encoding]::ASCII)
$luaImportLib = Join-Path $buildDir 'rime_lua.lib'
$dlltoolOut = Invoke-Tool $dlltool @('-d', $defPath, '-l', $luaImportLib, '-D', 'rime.dll') -Quiet
if (-not (Test-Path -LiteralPath $luaImportLib)) { throw 'dlltool did not produce rime_lua.lib' }

# ---------------------------------------------------------------------------------------------
# 2. Compile
# ---------------------------------------------------------------------------------------------
Write-Host '[2/5] Compiling'
$commonFlags = @('-std=c++17', '-O2', '-DNDEBUG', '-Wall', '-Wextra', '-Wno-unused-parameter',
    '-fno-strict-aliasing', '-I', $srcDir, '-I', $luaInc)
$avx2Define = '-DMSIME_NEURAL_AVX2=1'
$objs = @{}
function Compile-Object {
    param([string]$Name, [string]$Source, [string[]]$ExtraFlags)
    $obj = Join-Path $buildDir ($Name + '.o')
    $argsList = @($commonFlags) + $ExtraFlags + @('-c', (Join-Path $srcDir $Source), '-o', $obj)
    $out = Invoke-Tool $gxx $argsList
    if ($out) { $out | ForEach-Object { Write-Host "    $_" } }
    $script:objs[$Name] = $obj
    return $obj
}

Compile-Object 'sentence_model' 'sentence_model.cpp' @($avx2Define) | Out-Null
Compile-Object 'int8_linear_avx2' 'int8_linear_avx2.cpp' @($avx2Define, '-mavx2', '-mfma') | Out-Null
Compile-Object 'wenshu_neural' 'wenshu_neural.cpp' @($avx2Define) | Out-Null
Compile-Object 'luahost' 'luahost.cpp' @() | Out-Null

# ---------------------------------------------------------------------------------------------
# 3. Link (static C++ runtime; only OS DLLs + rime.dll may remain as imports)
# ---------------------------------------------------------------------------------------------
Write-Host '[3/5] Linking'
$staticRuntime = @('-static-libgcc', '-static-libstdc++', '-Wl,-Bstatic', '-lwinpthread', '-Wl,-Bdynamic')
$dllPath = Join-Path $OutDir 'wenshu_neural.dll'
$linkOut = Invoke-Tool $gxx (@('-shared', '-Wl,-s', '-o', $dllPath,
    $objs['wenshu_neural'], $objs['sentence_model'], $objs['int8_linear_avx2'], $luaImportLib) + $staticRuntime)
if ($linkOut) { $linkOut | ForEach-Object { Write-Host "    $_" } }

$scalarDll = Join-Path $OutDir 'wenshu_neural_scalar.dll'
if ($ScalarVariant -or $Parity) {
    $scalarDir = Join-Path $buildDir 'scalar'
    New-Item -ItemType Directory -Force -Path $scalarDir | Out-Null
    # The scalar variant must not contain any AVX2 code at all. Without MSIME_NEURAL_AVX2 neither
    # sentence_model.cpp nor the Lua wrapper references the AVX2 kernels, so that object is simply
    # left out of this test-only link.
    $scalarObjs = @()
    foreach ($unit in @(@('sentence_model', 'sentence_model.cpp', @()), @('wenshu_neural', 'wenshu_neural.cpp', @()))) {
        $o = Join-Path $scalarDir ($unit[0] + '.o')
        Invoke-Tool $gxx (@($commonFlags) + $unit[2] + @('-c', (Join-Path $srcDir $unit[1]), '-o', $o)) | Out-Null
        $scalarObjs += $o
    }
    Invoke-Tool $gxx (@('-shared', '-Wl,-s', '-o', $scalarDll, $scalarObjs[0], $scalarObjs[1], $luaImportLib) + $staticRuntime) | Out-Null
    $scalarAvx = & $objdump -d $scalarObjs[0], $scalarObjs[1] | Select-String -Pattern '\bvfmadd|\bymm|\bvzeroupper' -Quiet
    if ($scalarAvx) { throw 'scalar test variant unexpectedly contains AVX2/FMA instructions' }
    Write-Host "  scalar test variant (baseline x64, no AVX2 code): $scalarDll"
}

$hostExe = Join-Path $OutDir 'luahost.exe'
$hostOut = Invoke-Tool $gxx (@('-o', $hostExe, $objs['luahost'], $luaImportLib) + $staticRuntime)
if ($hostOut) { $hostOut | ForEach-Object { Write-Host "    $_" } }
# The test host resolves rime.dll by name; keep a read-only copy next to it inside dev\temp only.
$rimeCopy = Join-Path $OutDir 'rime.dll'
Copy-Item -LiteralPath $RimeDll -Destination $rimeCopy -Force

# ---------------------------------------------------------------------------------------------
# 4. Audit the produced DLL
# ---------------------------------------------------------------------------------------------
Write-Host '[4/5] Auditing dependencies and exports'
$dllDump = & $objdump -p $dllPath
if ($LASTEXITCODE -ne 0) { throw 'objdump failed on wenshu_neural.dll' }
$imports = @()
foreach ($line in $dllDump) {
    if ($line -match '^\s*DLL Name:\s*(\S+)\s*$') { $imports += $Matches[1] }
}
$imports = @($imports | Sort-Object -Unique)
$allowed = @('rime.dll', 'KERNEL32.dll', 'msvcrt.dll', 'ucrtbase.dll', 'USER32.dll', 'ADVAPI32.dll', 'bcrypt.dll', 'dbghelp.dll', 'ntdll.dll')
$unexpected = @($imports | Where-Object { ($allowed -notcontains $_) -and ($_ -notmatch '^api-ms-win-') })
if ($unexpected.Count -gt 0) { throw ("Unexpected DLL dependencies (runtime not fully static?): {0}" -f ($unexpected -join ', ')) }
$exportsFound = @()
foreach ($line in $dllDump) {
    if ($line -match '^\s*\[\s*\d+\]\s+\+base\[\s*\d+\]\s+[0-9a-fA-F]+\s+(\S+)\s*$') { $exportsFound += $Matches[1] }
}
if ($exportsFound -notcontains 'luaopen_wenshu_neural') { throw 'wenshu_neural.dll does not export luaopen_wenshu_neural' }

# Confirm the AVX2 code is confined to the dedicated object.
$avxObjFlags = & $objdump -d $objs['int8_linear_avx2'] | Select-String -Pattern '\bvfmadd|\bymm' -Quiet
$baseObjFlags = & $objdump -d $objs['wenshu_neural'], $objs['sentence_model'] | Select-String -Pattern '\bvfmadd|\bymm' -Quiet
if (-not $avxObjFlags) { throw 'int8_linear_avx2.o contains no AVX2/FMA instructions; -mavx2/-mfma flags were not applied' }
if ($baseObjFlags) { throw 'wenshu_neural.o or sentence_model.o contains AVX2/FMA instructions; baseline objects were compiled with AVX2 enabled' }

$hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $dllPath).Hash.ToLowerInvariant()
$size = (Get-Item -LiteralPath $dllPath).Length
Write-Host ("  {0}" -f $dllPath)
Write-Host ("  size={0} bytes  sha256={1}" -f $size, $hash)
Write-Host ("  imports: {0}" -f ($imports -join ', '))
Write-Host ("  exports: {0}" -f ($exportsFound -join ', '))
Write-Host '  AVX2/FMA instructions: int8_linear_avx2.o only (baseline objects clean)'

# ---------------------------------------------------------------------------------------------
# 5. Optional tests
# ---------------------------------------------------------------------------------------------
if ($Test) {
    Write-Host '[5/5] Running Lua tests through rime.dll-hosted luahost.exe'
    $testScript = Join-Path $srcDir 'tests\test_neural.lua'
    & $hostExe $testScript $dllPath $ModelSmall $ModelDesktop $OutDir
    if ($LASTEXITCODE -ne 0) { throw "Lua tests failed with exit code $LASTEXITCODE" }
    Write-Host ("  benchmark: {0} short-batch iterations (long batch uses half, cold-prefix cases fewer)" -f $BenchIterations)
    $benchScript = Join-Path $srcDir 'tests\bench_neural.lua'
    $benchJson = Join-Path $OutDir 'bench-results.json'
    & $hostExe $benchScript $dllPath $ModelSmall $ModelDesktop ([string]$BenchIterations) $benchJson 'both'
    if ($LASTEXITCODE -ne 0) { throw "Lua benchmark failed with exit code $LASTEXITCODE" }
} else {
    Write-Host '[5/5] Skipped tests (pass -Test to run)'
}

if ($Parity) {
    Write-Host '[parity] Comparing AVX2 and scalar kernels'
    $dumpScript = Join-Path $srcDir 'tests\score_dump.lua'
    $compareScript = Join-Path $srcDir 'tests\parity_compare.lua'
    $avx2Dump = Join-Path $OutDir 'scores-avx2.txt'
    $scalarDump = Join-Path $OutDir 'scores-scalar.txt'
    & $hostExe $dumpScript $dllPath $ModelSmall $ModelDesktop $avx2Dump
    if ($LASTEXITCODE -ne 0) { throw "AVX2 score dump failed with exit code $LASTEXITCODE" }
    & $hostExe $dumpScript $scalarDll $ModelSmall $ModelDesktop $scalarDump
    if ($LASTEXITCODE -ne 0) { throw "scalar score dump failed with exit code $LASTEXITCODE" }
    & $hostExe $compareScript $avx2Dump $scalarDump '1e-4'
    if ($LASTEXITCODE -ne 0) { throw "AVX2/scalar parity check failed with exit code $LASTEXITCODE" }
}
Write-Host 'Build complete.'
