@echo off
setlocal
cd /d "%~dp0"
set "DOSBOX=C:\Program Files (x86)\DOSBox-0.74-3\DOSBox.exe"
set "PROJECT=%~sdp0"
set "PROJECT=%PROJECT:~0,-1%"
if exist "%DOSBOX%" goto dosbox_ok
echo DOSBox was not found at: %DOSBOX%
pause
exit /b 1
:dosbox_ok
if not exist MARIO.COM call build.bat
if exist MARIO.COM for %%I in (MARIO.COM) do if %%~zI LSS 1 call build.bat
if exist MARIO.COM goto output_exists
echo MARIO.COM could not be built.
pause
exit /b 1
:output_exists
for %%I in (MARIO.COM) do if %%~zI GEQ 1 goto output_valid
echo MARIO.COM is empty and could not be built.
pause
exit /b 1
:output_valid
"%DOSBOX%" -c "mount c %PROJECT%" -c "config -set cpu cycles=20000" -c "c:" -c "MARIO.COM" -c "exit"
