@echo off
chcp 65001 >nul
rem Установка MarkRect для текущего пользователя. Права администратора не нужны.
set "PLUG=%APPDATA%\Autodesk\ApplicationPlugins"
set "DST=%PLUG%\MarkRect.bundle"
if not exist "%~dp0MarkRect.bundle\PackageContents.xml" (
  echo Не найдена папка MarkRect.bundle рядом с этим файлом. Сначала распакуй архив целиком.
  pause
  exit /b 1
)
if not exist "%PLUG%" mkdir "%PLUG%"
if exist "%DST%" rmdir /s /q "%DST%"
xcopy "%~dp0MarkRect.bundle" "%DST%\" /E /I /Y /Q >nul
powershell -NoProfile -Command "Get-ChildItem -Recurse -LiteralPath (Join-Path $env:APPDATA 'Autodesk\ApplicationPlugins\MarkRect.bundle') | Unblock-File" 2>nul
echo.
echo Готово. MarkRect установлен в:
echo   %DST%
echo Перезапусти AutoCAD.
echo.
pause
