@echo off
setlocal
title Fix Vive Pro Direct Display Mode (AMD)

set "SCRIPT=%~dp0fix_vive_pro_direct_mode.ps1"

if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" (
    set "PS_EXE=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
) else (
    set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
)

echo ==================================================
echo  HTC Vive Pro AMD Direct Display Mode Fix
echo ==================================================
echo.
"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
set "EXIT_CODE=%ERRORLEVEL%"
echo.
if %EXIT_CODE%==0 (
    echo Done! You can close this window and launch SteamVR.
) else (
    echo Something went wrong ^(exit code %EXIT_CODE%^).
)
echo.
pause
exit /b %EXIT_CODE%
