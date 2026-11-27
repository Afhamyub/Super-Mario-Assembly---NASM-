@echo off
setlocal
cd /d "%~dp0"

if not exist "C:\nasm\nasm-win64.exe" (
    echo Windows NASM was not found at C:\nasm\nasm-win64.exe
    exit /b 1
)

"C:\nasm\nasm-win64.exe" -f bin -o MARIO.NEW mario.asm
if errorlevel 1 exit /b 1
if not exist MARIO.NEW exit /b 1
for %%I in (MARIO.NEW) do if %%~zI LSS 1 exit /b 1
move /y MARIO.NEW MARIO.COM >nul
echo Built MARIO.COM
