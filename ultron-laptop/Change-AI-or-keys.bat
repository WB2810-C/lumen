@echo off
rem Asks Ultron's setup questions again: which AI, its key, Gmail, Calendar, Telegram.
if not exist "%LOCALAPPDATA%\Ultron\src\Start Ultron.cmd" (
  echo Ultron isn't installed yet. Run Install-Ultron.bat first.
  pause
  exit /b 1
)
echo Quit Ultron first: right-click its icon near the clock, then Quit.
pause
call "%LOCALAPPDATA%\Ultron\src\Start Ultron.cmd" --setup
