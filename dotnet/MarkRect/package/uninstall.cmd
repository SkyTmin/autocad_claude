@echo off
chcp 65001 >nul
set "DST=%APPDATA%\Autodesk\ApplicationPlugins\MarkRect.bundle"
if exist "%DST%" rmdir /s /q "%DST%"
echo MarkRect удалён. Файлы с рамками остались в %APPDATA%\MarkRect, их можно удалить вручную.
pause
