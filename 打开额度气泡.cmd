@echo off
set "QB=%LOCALAPPDATA%\QuotaBubble"
if exist "%QB%\QuotaBubble.exe" (
  start "" "%QB%\QuotaBubble.exe"
) else if exist "%QB%\launch-hidden.vbs" (
  start "" wscript.exe "%QB%\launch-hidden.vbs"
) else (
  echo Not installed yet. Run the install script first.
  pause
)
