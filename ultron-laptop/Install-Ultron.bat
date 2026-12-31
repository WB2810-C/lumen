@echo off
rem Installs Ultron on this laptop, or repairs an installation. Double-click it.
title Ultron - laptop installer
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-Ultron.ps1"
echo.
pause
