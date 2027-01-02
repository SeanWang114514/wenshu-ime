@echo off
call D:\BuildTools\VC\Auxiliary\Build\vcvarsall.bat x64
cd /d D:\weasel-build\vmenu-cancel-20270102
set INCLUDE=D:\weasel-build\vmenu-test-deps\Microsoft.VC.14.44.17.14.ATL.Headers.base\Contents\VC\Tools\MSVC\14.44.35207\atlmfc\include;%INCLUDE%
cl /nologo /std:c++17 /EHsc /MT /utf-8 /DUNICODE /D_UNICODE /Iinclude /ID:\weasel-build\weasel\deps\boost_1_84_0 test\TestMenuCancellation.cpp /Femsbuild\Release\x64\TestMenuCancellation.exe /Fomsbuild\Release\x64\TestMenuCancellation.obj /link ole32.lib uuid.lib advapi32.lib
if errorlevel 1 exit /b %errorlevel%
msbuild\Release\x64\TestMenuCancellation.exe D:\weasel-build\vmenu-cancel-20270102\output\wenshux64.dll
