@echo off
rem Starts the test launcher with its own sign-ins, settings and games in this folder.
set "APPDATA=%~dp0data\roaming"
set "LOCALAPPDATA=%~dp0data\local"
if not exist "%APPDATA%" mkdir "%APPDATA%"
if not exist "%LOCALAPPDATA%" mkdir "%LOCALAPPDATA%"
start "" "%~dp0BlaziumLauncher.exe" %*
