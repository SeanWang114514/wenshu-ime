@echo off
call D:\BuildTools\VC\Auxiliary\Build\vcvarsall.bat x64
cd /d D:\weasel-build\vmenu-cancel-20270102
set INCLUDE=D:\weasel-build\vmenu-test-deps\Microsoft.VC.14.44.17.14.ATL.Headers.base\Contents\VC\Tools\MSVC\14.44.35207\atlmfc\include;%INCLUDE%
set LIB=D:\weasel-build\vmenu-test-deps\Microsoft.VC.14.44.17.14.ATL.X64.base\Contents\VC\Tools\MSVC\14.44.35207\atlmfc\lib\x64;%LIB%
cl /nologo /std:c++17 /EHsc /MT /utf-8 /DUNICODE /D_UNICODE /Iinclude /ID:\weasel-build\weasel\deps\boost_1_84_0 test\TestCandidateBounds.cpp /Femsbuild\Release\x64\TestCandidateBounds.exe /Fomsbuild\Release\x64\TestCandidateBounds.obj /link msbuild\Release\x64\WeaselUI.lib ole32.lib uuid.lib advapi32.lib user32.lib gdi32.lib gdiplus.lib usp10.lib shell32.lib atls.lib
if errorlevel 1 exit /b %errorlevel%
msbuild\Release\x64\TestCandidateBounds.exe D:\weasel-build\vmenu-test-deps
