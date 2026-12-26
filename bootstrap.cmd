@echo off
rem bootstrap.cmd — 首次安装 (Windows): 把 admin 业务源码、CLI 包装脚本 cli/cli.cmd 与前端资源装入纯新 lula 骨架
rem
rem 纯新骨架里还没有 <runtime>\cli (CLI 由源码安装进来), 因此首次安装用本脚本:
rem   1) 定位 runtime 骨架与其中的 lula.exe 宿主
rem   2) 切到 runtime 后, 用宿主执行源码里的 lula\lualib\admin\cli.lua init
rem   3) 安装完成后在 runtime 内使用 cli.cmd <command>
rem 说明: 前端源码位于仓库 web\ 目录, 默认 --web 为 <repo>\web (也可传包含 web\ 的仓库根)
rem 用法: bootstrap.cmd --runtime <runtime> [--src <admin源码>] [--web <前端根>] [--link] [--no-web]
rem 默认: --src <repo>\lula, --web <repo>\web; --runtime 也可用环境变量 LULA_ADMIN_RUNTIME / LULA_ADMIN_APP_DIR
setlocal EnableExtensions

set "HERE=%~dp0"
if "%HERE:~-1%"=="\" set "HERE=%HERE:~0,-1%"
set "RT="
set "SRC=%HERE%\lula"
set "WEB=%HERE%\web"
set "LINK="
set "NO_WEB="

:parse
if "%~1"=="" goto parsed
if /i "%~1"=="-h" goto usage
if /i "%~1"=="--help" goto usage
if /i "%~1"=="--link" (
  set "LINK=--link"
  shift
  goto parse
)
if /i "%~1"=="--no-web" (
  set "NO_WEB=--no-web"
  shift
  goto parse
)
if /i "%~1"=="--runtime" (
  if "%~2"=="" goto missing_value
  set "RT=%~2"
  shift
  shift
  goto parse
)
if /i "%~1"=="--src" (
  if "%~2"=="" goto missing_value
  set "SRC=%~2"
  shift
  shift
  goto parse
)
if /i "%~1"=="--web" (
  if "%~2"=="" goto missing_value
  set "WEB=%~2"
  shift
  shift
  goto parse
)
set "ARG=%~1"
if /i "%ARG:~0,10%"=="--runtime=" (
  set "RT=%ARG:~10%"
  shift
  goto parse
)
if /i "%ARG:~0,6%"=="--src=" (
  set "SRC=%ARG:~6%"
  shift
  goto parse
)
if /i "%ARG:~0,6%"=="--web=" (
  set "WEB=%ARG:~6%"
  shift
  goto parse
)
echo [lula_admin bootstrap] 未知参数: %~1, 运行 bootstrap.cmd --help 查看用法 1>&2
exit /b 2

:missing_value
echo [lula_admin bootstrap] 参数 %~1 需要值 1>&2
exit /b 2

:usage
echo bootstrap — 首次安装 admin 到纯新 lula 骨架 (runtime)
echo.
echo 用法: bootstrap.cmd --runtime DIR [--src DIR] [--web DIR] [--link] [--no-web]
echo.
echo 选项:
echo   --runtime DIR   目标 runtime 目录 (lula 骨架; 也可用 LULA_ADMIN_RUNTIME)
echo   --src DIR       admin 源码根 (默认 ^<repo^>\lula)
echo   --web DIR       前端静态资源根目录 (默认 ^<repo^>\web; 也可传包含 web\ 的仓库根)
echo   --link          传给 init (仅 POSIX 支持开发链接, Windows 请勿使用)
echo   --no-web        跳过前端资源同步 (传给 init)
echo   -h, --help      显示帮助
echo.
echo 安装完成后在 runtime 目录内使用 cli.cmd ^<command^>。
exit /b 0

:parsed
if not defined RT if defined LULA_ADMIN_RUNTIME set "RT=%LULA_ADMIN_RUNTIME%"
if not defined RT if defined LULA_ADMIN_APP_DIR set "RT=%LULA_ADMIN_APP_DIR%"
if not defined RT (
  echo [lula_admin bootstrap] 缺少 --runtime 参数, 或设置环境变量 LULA_ADMIN_RUNTIME 1>&2
  exit /b 2
)
for %%I in ("%RT%") do set "RT=%%~fI"
if not exist "%RT%\lualib\ccompatible.lua" (
  echo [lula_admin bootstrap] 不是有效的 lula 骨架目录, 需包含 lualib\ccompatible.lua 与 scripts\: %RT% 1>&2
  exit /b 2
)
if not exist "%RT%\scripts\" (
  echo [lula_admin bootstrap] 不是有效的 lula 骨架目录, 需包含 lualib\ccompatible.lua 与 scripts\: %RT% 1>&2
  exit /b 2
)
if not exist "%RT%\lula.exe" (
  echo [lula_admin bootstrap] runtime 缺少 lula.exe 宿主: %RT%\lula.exe 1>&2
  exit /b 2
)
for %%I in ("%SRC%") do set "SRC=%%~fI"
if "%SRC:~-1%"=="\" set "SRC=%SRC:~0,-1%"
if not exist "%SRC%\lualib\admin\init.lua" (
  echo [lula_admin bootstrap] 不是有效的 admin 源码目录, 需包含 lualib\admin\init.lua 与 lualib\admin\cli.lua: %SRC% 1>&2
  exit /b 2
)
if not exist "%SRC%\lualib\admin\cli.lua" (
  echo [lula_admin bootstrap] 不是有效的 admin 源码目录, 需包含 lualib\admin\init.lua 与 lualib\admin\cli.lua: %SRC% 1>&2
  exit /b 2
)

set "EXTRA="
if defined NO_WEB goto skip_web
for %%I in ("%WEB%") do set "WEB=%%~fI"
if "%WEB:~-1%"=="\" set "WEB=%WEB:~0,-1%"
if not exist "%WEB%\index.html" if exist "%WEB%\web\index.html" if exist "%WEB%\web\component\" set "WEB=%WEB%\web"
if not exist "%WEB%\index.html" (
  echo [lula_admin bootstrap] 不是有效的前端源目录, 需包含 index.html 与 component\, 或为其 web\ 子目录: %WEB%; 可用 --web DIR 指定, 或 --no-web 跳过 1>&2
  exit /b 2
)
if not exist "%WEB%\component\" (
  echo [lula_admin bootstrap] 不是有效的前端源目录, 需包含 index.html 与 component\, 或为其 web\ 子目录: %WEB%; 可用 --web DIR 指定, 或 --no-web 跳过 1>&2
  exit /b 2
)
set "EXTRA=--web "%WEB%""
:skip_web
if defined NO_WEB set "EXTRA=--no-web"
if defined LINK set "EXTRA=%EXTRA% --link"

cd /d "%RT%" || (
  echo [lula_admin bootstrap] 无法进入 runtime 目录: %RT% 1>&2
  exit /b 2
)
"%RT%\lula.exe" "%SRC%\lualib\admin\cli.lua" init --runtime "%RT%" --src "%SRC%" %EXTRA%
exit /b %ERRORLEVEL%
