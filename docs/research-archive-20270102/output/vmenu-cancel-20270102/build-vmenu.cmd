@echo off
call D:\BuildTools\VC\Auxiliary\Build\vcvarsall.bat %1
if errorlevel 1 exit /b %errorlevel%
cd /d D:\weasel-build\vmenu-cancel-20270102
set INCLUDE=D:\weasel-build\vmenu-test-deps\Microsoft.VC.14.44.17.14.ATL.Headers.base\Contents\VC\Tools\MSVC\14.44.35207\atlmfc\include;%INCLUDE%
set LIB=D:\weasel-build\vmenu-test-deps\Microsoft.VC.14.44.17.14.ATL.%2.base\Contents\VC\Tools\MSVC\14.44.35207\atlmfc\lib\%1;%LIB%
set BUILD_ARGS=/p:Configuration=Release /p:Platform=%3 /p:PlatformToolset=v143 /p:WindowsTargetPlatformVersion=10.0.26100.0 /p:ATL_KeyFile=D:\weasel-build\vmenu-test-deps\Microsoft.VC.14.44.17.14.ATL.%2.base\Contents\VC\Tools\MSVC\14.44.35207\atlmfc\lib\%1\atls.lib /m:2 /nologo /v:minimal
msbuild weasel.sln /t:WeaselTSF;WeaselServer %BUILD_ARGS%
if errorlevel 1 exit /b %errorlevel%
msbuild test\TestResponseParser\TestResponseParser.vcxproj /p:SolutionDir=D:\weasel-build\vmenu-cancel-20270102\ %BUILD_ARGS%
