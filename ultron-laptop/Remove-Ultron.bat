@echo off
rem Removes Ultron from this laptop. Git, uv, Node.js and Ollama stay.
title Ultron - remove
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-Ultron.ps1" -Remove
echo.
pause
