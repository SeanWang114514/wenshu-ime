param(
  [string]$Build = 'D:\wenshu-native-topn\src\librime\build',
  [string]$Source = 'D:\wenshu-native-topn\joint-repick-20270102\nova_lm.cc'
)
$ErrorActionPreference = 'Stop'
$original = 'D$:\wenshu-native-topn\src\librime\plugins\nova-lm\nova_lm.cc'
$ninja = [IO.File]::ReadAllText((Join-Path $Build 'build.ninja'))
if (($ninja.Split([string[]]@($original), [StringSplitOptions]::None)).Length -ne 2) {
  throw 'Expected exactly one pinned Nova compilation input'
}
$replacement = $Source.Replace(':', '$:')
$generated = Join-Path $Build 'build-joint-repick.ninja'
[IO.File]::WriteAllText($generated, $ninja.Replace($original, $replacement))
$command = 'call "D:\BuildTools\VC\Auxiliary\Build\vcvarsall.bat" x64 && "D:\BuildTools\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe" -f build-joint-repick.ninja bin/rime.dll -j2'
Push-Location $Build
try {
  & cmd.exe /d /c $command
  if ($LASTEXITCODE -ne 0) { throw "Native build failed: $LASTEXITCODE" }
} finally {
  Pop-Location
}
