@echo off
setlocal enabledelayedexpansion
rem Кодировка консоли. Без этого русский текст - и наш, и сообщения
rem компилятора - выводится кашей: файл в одной кодировке, консоль
rem в другой. Переключаем явно, а сам файл храним в CP1251.
chcp 1251 >nul
title Установка GeoClaude

set "REPO_=SkyTmin/autocad_claude"
set "BRANCH_=claude/project-status-check-h0n2w"

rem ---------------------------------------------------------------
rem САМООБНОВЛЕНИЕ. Первым делом установщик проверяет самого себя.
rem
rem Зачем: в папке загрузок скапливаются копии, и запускается не та.
rem
rem CachePolicy обязателен. WebClient по умолчанию берёт файл из кэша
rem САМОЙ WINDOWS, и никакие хвосты в адресе на это не влияют: сервер
rem отдаёт свежее, а на диск ложится вчерашнее.
rem Симптом при этом обманчив - установка идёт, файлы качаются, но
rem ошибка повторяется слово в слово, потому что работает прошлая
rem версия. Догадаться об этом со стороны почти невозможно.
rem
rem Сравниваем побайтно и, если файл на сервере другой, передаём
rem работу ему. Слово fresh в аргументах не даёт зациклиться.
rem ---------------------------------------------------------------
if /i "%~1"=="fresh" goto :main
set "NEWSELF=%TEMP%\gc_install_fresh.bat"
del /q "%NEWSELF%" 2>nul
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
 "& { [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; $wc=New-Object Net.WebClient; try { $wc.Proxy=[Net.WebRequest]::GetSystemWebProxy(); $wc.Proxy.Credentials=[Net.CredentialCache]::DefaultCredentials } catch {}; $wc.Headers.Add('User-Agent','GeoClaude'); $wc.CachePolicy=New-Object Net.Cache.RequestCachePolicy([Net.Cache.RequestCacheLevel]::NoCacheNoStore); $wc.Headers.Add('Cache-Control','no-cache'); $wc.Headers.Add('Pragma','no-cache'); try { $wc.DownloadFile('https://raw.githubusercontent.com/%REPO_%/%BRANCH_%/install/install.bat?t=%RANDOM%%RANDOM%','%NEWSELF%') } catch { exit 1 } }"
if exist "%NEWSELF%" (
  fc /b "%~f0" "%NEWSELF%" >nul 2>&1
  if errorlevel 1 (
    echo.
    echo [i] Этот установщик устарел. Запускаю свежий.
    echo.
    call "%NEWSELF%" fresh
    goto :eof
  )
)

:main

set "REPO=SkyTmin/autocad_claude"
set "BRANCH=claude/project-status-check-h0n2w"
set "RAW=https://raw.githubusercontent.com/%REPO%/%BRANCH%"
set "HOME_DIR=%APPDATA%\Autodesk\ApplicationPlugins\GeoClaude.bundle"

echo.
echo ==================================================
echo   GeoClaude - установка  (установщик 5)
echo ==================================================
echo.
echo Ставлю сюда:
echo   %HOME_DIR%
echo.
echo После этого команды будут грузиться при запуске
echo Civil 3D сами. APPLOAD и NETLOAD руками больше
echo не нужны, а обновление - команда GCU внутри CAD.
echo.

rem ---------------------------------------------------------------
rem Папки
rem ---------------------------------------------------------------
if not exist "%HOME_DIR%\Contents\lisp" mkdir "%HOME_DIR%\Contents\lisp"
if not exist "%HOME_DIR%\Contents\net"  mkdir "%HOME_DIR%\Contents\net"

rem ---------------------------------------------------------------
rem Качаем. PowerShell есть в любой Windows, ставить ничего не надо.
rem TLS 1.2 включаем явно: без него GitHub рвёт соединение
rem на Windows 7 и 8, а сообщение при этом невнятное.
rem ---------------------------------------------------------------
set FAIL=0

call :get "install/PackageContents.xml"          "%HOME_DIR%\pc-lisp.xml"
call :get "install/PackageContents-net.xml"      "%HOME_DIR%\pc-net.xml"
call :get "src/lisp/commands/gc-update.lsp"      "%HOME_DIR%\Contents\lisp\gc-update.lsp"
call :get "src/lisp/commands/kg.lsp"             "%HOME_DIR%\Contents\lisp\kg.lsp"
call :get "src/lisp/commands/ol.lsp"             "%HOME_DIR%\Contents\lisp\ol.lsp"
call :get "src/lisp/commands/vo.lsp"             "%HOME_DIR%\Contents\lisp\vo.lsp"
call :get "src/lisp/commands/sv.lsp"             "%HOME_DIR%\Contents\lisp\sv.lsp"
call :get "src/lisp/commands/vid.lsp"            "%HOME_DIR%\Contents\lisp\vid.lsp"
call :get "src/lisp/commands/rs.lsp"             "%HOME_DIR%\Contents\lisp\rs.lsp"
call :get "src/lisp/commands/sred.lsp"           "%HOME_DIR%\Contents\lisp\sred.lsp"
call :get "src/lisp/commands/lwdeep.lsp"         "%HOME_DIR%\Contents\lisp\lwdeep.lsp"
call :get "src/lisp/commands/randz.lsp"          "%HOME_DIR%\Contents\lisp\randz.lsp"
call :get "src/dotnet/GcSurface/GcSurface.cs"    "%HOME_DIR%\Contents\net\GcSurface.cs"
call :get "src/dotnet/GcSurface/build.bat"       "%HOME_DIR%\Contents\net\build.bat"
call :get "install/acaddoc.lsp"                  "%HOME_DIR%\acaddoc.lsp"

if %FAIL% GTR 0 (
  echo.
  echo ==================================================
  echo   НЕ СКАЧАЛОСЬ ФАЙЛОВ: %FAIL%
  echo ==================================================
  echo.
  echo Смотрите код HTTP в строках выше:
  echo.
  echo   404 - репозиторий закрыт, либо ветка или файл
  echo         переименованы. Из закрытого репозитория
  echo         анонимно не скачать ничем.
  echo   403 - доступ запрещён сетью или прокси.
  echo   текст ошибки вместо кода - сеть, DNS, VPN.
  echo.
  echo Ветка, из которой качаю:
  echo   %BRANCH%
  echo.
  goto :end
)

rem ---------------------------------------------------------------
rem Модуль .NET. Он НЕОБЯЗАТЕЛЕН: не собрался - команды работают,
rem только край области считается приближённо. Поэтому неудача
rem сборки не считается неудачей установки.
rem ---------------------------------------------------------------
echo.
echo --------------------------------------------------
echo   Собираю модуль .NET (необязательный)
echo --------------------------------------------------
echo Это занимает несколько секунд. Ход сборки ниже.
echo.
rem Дата файлов - самый быстрый способ увидеть, что на диск лёг свежий
rem файл, а не вчерашний из кэша. Раньше это выяснялось по косвенным
rem признакам в тексте ошибки.
for %%f in ("%HOME_DIR%\Contents\net\build.bat" "%HOME_DIR%\Contents\net\GcSurface.cs") do echo   %%~tf  %%~nxf
echo.

rem GC_NOPAUSE: сборщик не должен ждать нажатия клавиши. Его вывод
rem уходит в лог, и пауза выглядела бы как намертво замерший экран.
set GC_NOPAUSE=1
pushd "%HOME_DIR%\Contents\net"
call build.bat >build.log 2>&1
popd
set GC_NOPAUSE=

rem Лог показываем на экран целиком: молчащая установка - это ровно то,
rem из-за чего в прошлый раз было непонятно, работает она или встала.
type "%HOME_DIR%\Contents\net\build.log"
echo.

rem ---------------------------------------------------------------
rem Описание пакета кладём ПОД ФАКТ.
rem
rem Если в описании указан модуль, которого на диске нет, AutoCAD
rem отвергает ВЕСЬ пакет - вместе с командами. То есть несобравшийся
rem необязательный модуль утащил бы за собой и то, что работает без него.
rem Поэтому вариант с .NET ставится только когда dll реально собрана.
rem ---------------------------------------------------------------
if exist "%HOME_DIR%\Contents\net\GcSurface.dll" (
  copy /y "%HOME_DIR%\pc-net.xml" "%HOME_DIR%\PackageContents.xml" >nul
  echo [ok] GcSurface.dll собран - край области будет браться у поверхности
) else (
  copy /y "%HOME_DIR%\pc-lisp.xml" "%HOME_DIR%\PackageContents.xml" >nul
  echo [i]  GcSurface.dll не собрался - это не страшно.
  echo      Команды работают без него, край области считается
  echo      приближённо. Ставлю описание пакета без модуля,
  echo      чтобы команды загрузились.
  echo      Подробности: %HOME_DIR%\Contents\net\build.log
)
del /q "%HOME_DIR%\pc-lisp.xml" "%HOME_DIR%\pc-net.xml" 2>nul

rem ---------------------------------------------------------------
rem АВТОЗАГРУЗКА через acaddoc.lsp.
rem
rem Пакет .bundle в ApplicationPlugins подхватывается не всегда и молча:
rem ни сообщения, ни способа узнать почему. acaddoc.lsp AutoCAD читает
rem САМ при открытии каждого чертежа - это работает везде.
rem
rem Чужой acaddoc.lsp не затираем: если он уже есть и не наш, делаем
rem резервную копию и дописываем свой блок в конец. Затереть чужую
rem настройку - худшее, что может сделать установщик.
rem ---------------------------------------------------------------
echo.
echo --------------------------------------------------
echo   Прописываю автозагрузку
echo --------------------------------------------------
set AUTO=0
for /d %%a in ("%APPDATA%\Autodesk\C3D*") do (
  for /d %%b in ("%%a\*") do (
    if exist "%%b\Support" call :autoload "%%b\Support"
  )
)
if !AUTO! EQU 0 (
  echo [!] Не нашёл папку поддержки Civil 3D.
  echo     Команды придётся грузить вручную: APPLOAD файла
  echo     %HOME_DIR%\Contents\lisp\gc-update.lsp
) else (
  echo [ok] автозагрузка прописана, папок: !AUTO!
)

echo.
echo ==================================================
echo   ГОТОВО
echo ==================================================
echo.
echo Дальше:
echo   1. Запустите Civil 3D (если он открыт - перезапустите).
echo   2. Команды загрузятся сами - NETLOAD и APPLOAD не нужны.
echo   3. Проверить: наберите GCV - покажет, что лежит на диске
echo      и загрузился ли модуль .NET.
echo.
echo Обновлять команды: GCU прямо в командной строке CAD.
echo Перезапуск CAD при этом не нужен.
echo.
echo Если команды всё же не появились - GCLOAD загрузит их
echo с диска, а APPLOAD файла
echo   %HOME_DIR%\Contents\lisp\gc-update.lsp
echo остаётся крайним запасным путём.
echo.
echo Если команда GCV не находится - значит CAD не подхватил
echo пакет. Запасной путь: APPLOAD и выбрать файл
echo   %HOME_DIR%\Contents\lisp\gc-update.lsp
echo Дальше всё как обычно, включая GCU.
echo.
goto :end

rem ---------------------------------------------------------------
rem Закачка одного файла.
rem
rem К адресу добавляется случайный хвост. Без него GitHub несколько минут
rem отдаёт файл из кэша, и установщик тихо ставит прошлую версию -
rem ошибка выглядит как "правка не помогла", хотя правки просто нет.
rem
rem WebClient, а не Invoke-WebRequest: он сам ходит через системный
rem прокси, а это как раз случай VPN и рабочих сетей.
rem
rem Сообщения от PowerShell печатаем латиницей: bat идёт в CP866,
rem PowerShell отвечает в другой кодировке, и русский текст между ними
rem превращается в кашу. Код ответа важнее красоты.
rem
rem Восклицательные знаки в echo внутри этого блока не используем:
rem при включённом отложенном раскрытии они съедаются, и сообщение
rem выходит пустым - на этом уже обожглись.
rem ---------------------------------------------------------------
:get
echo   качаю %~1
rem curl не кэширует вообще - в отличие от WebClient, который умеет
rem отдать файл из кэша Windows, и тогда сервер присылает свежее,
rem а на диск ложится вчерашнее. Он входит в Windows 10 с 2018 года;
rem если его нет, остаётся PowerShell.
if exist "%SystemRoot%\System32\curl.exe" (
  "%SystemRoot%\System32\curl.exe" -s -f -L --retry 2 -H "Cache-Control: no-cache" -H "Pragma: no-cache" -o "%~2" "%RAW%/%~1?t=%RANDOM%%RANDOM%"
  if errorlevel 1 (
    echo         НЕ СКАЧАЛОСЬ
    set /a FAIL=!FAIL!+1
  )
  exit /b 0
)
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
 "& { [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; $u='%RAW%/%~1?t=%RANDOM%%RANDOM%'; $wc=New-Object Net.WebClient; try { $wc.Proxy=[Net.WebRequest]::GetSystemWebProxy(); $wc.Proxy.Credentials=[Net.CredentialCache]::DefaultCredentials } catch {}; $wc.Headers.Add('User-Agent','GeoClaude'); $wc.CachePolicy=New-Object Net.Cache.RequestCachePolicy([Net.Cache.RequestCacheLevel]::NoCacheNoStore); $wc.Headers.Add('Cache-Control','no-cache'); $wc.Headers.Add('Pragma','no-cache'); try { $wc.DownloadFile($u,'%~2') } catch { $c=0; if ($_.Exception.Response) { $c=[int]$_.Exception.Response.StatusCode }; if ($c -gt 0) { Write-Host ('        HTTP ' + $c) } else { Write-Host ('        ' + $_.Exception.Message) }; exit 1 } }"
if errorlevel 1 (
  echo         НЕ СКАЧАЛОСЬ
  set /a FAIL=!FAIL!+1
)
exit /b 0

:autoload
if exist "%~1\acaddoc.lsp" (
  findstr /i /c:"GeoClaude" "%~1\acaddoc.lsp" >nul
  if errorlevel 1 (
    copy /y "%~1\acaddoc.lsp" "%~1\acaddoc.lsp.bak" >nul
    type "%HOME_DIR%\acaddoc.lsp" >> "%~1\acaddoc.lsp"
    echo   дописал в  %~1
  ) else (
    echo   уже прописано  %~1
  )
) else (
  copy /y "%HOME_DIR%\acaddoc.lsp" "%~1\acaddoc.lsp" >nul
  echo   прописал  %~1
)
set /a AUTO=!AUTO!+1
exit /b 0

:end
pause
