@echo off
rem lula/cli.cmd - lula_admin CLI wrapper (Windows): equivalent to lula.exe scripts\admin\cli.lua
rem synced to runtime root <runtime>\cli.cmd; usage: cli.cmd <command> [options]
"%~dp0lula.exe" "%~dp0scripts\admin\cli.lua" %*
