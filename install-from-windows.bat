@echo off
rem Install on a Steam Frame over SSH, from Windows. Add -Uninstall to remove.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\install-from-windows.ps1" %*
set "status=%errorlevel%"
rem Keep the window open when started by double-click (which passes no options).
if "%~1"=="" echo %cmdcmdline% | find /i "%~nx0" >nul && pause
exit /b %status%
