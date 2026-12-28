@echo off
rem Starts the test launcher with its own sign-ins, settings and games in this folder.
set "APPDATA=%~dp0data\roaming"
set "LOCALAPPDATA=%~dp0data\local"
rem Its own port, so it can run beside the installed launcher.
set "BLAZIUM_TEST_SINGLE_INSTANCE_PORT=39319"
if not exist "%APPDATA%" mkdir "%APPDATA%"
if not exist "%LOCALAPPDATA%" mkdir "%LOCALAPPDATA%"
start "" "%~dp0BlaziumLauncher.exe" %*
