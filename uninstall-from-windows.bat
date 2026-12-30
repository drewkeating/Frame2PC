@echo off
rem Remove Frame2PC from a Steam Frame over SSH, from Windows.
call "%~dp0install-from-windows.bat" -Uninstall %*
set "status=%errorlevel%"
rem Keep the window open when started by double-click (which passes no options).
if "%~1"=="" echo %cmdcmdline% | find /i "%~nx0" >nul && pause
exit /b %status%
