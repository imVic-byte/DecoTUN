@echo off
chcp 65001 >nul
title DecoTUN - Transparent TCP/UDP Gateway via Android TV

net session >nul 2>&1
if %errorlevel% neq 0 goto elevate
goto main

:elevate
echo Solicitando permisos de Administrador para crear la interfaz virtual DecoTUN...
powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b

:main
for %%I in ("%~dp0..") do set "REPO_ROOT=%%~fI"
set "SINGBOX_EXE=%REPO_ROOT%\bin\sing-box.exe"
set "CONFIG_FILE=%REPO_ROOT%\configs\windows-client.json"

if not exist "%SINGBOX_EXE%" goto nobin

cd /d "%REPO_ROOT%"

echo ============================================================
echo   DecoTUN - Enrutando trafico TCP+UDP via 10.10.10.2:1080
echo ============================================================
echo.
echo [1/2] Verificando conexion con SOCKS5 en el TV Box 10.10.10.2:1080...
powershell -NoProfile -Command "$t = New-Object System.Net.Sockets.TcpClient; $r = $t.BeginConnect('10.10.10.2', 1080, $null, $null); if ($r.AsyncWaitHandle.WaitOne(1500, $false) -and $t.Connected) { $t.Close(); exit 0 } else { $t.Close(); exit 1 }"
if %errorlevel% neq 0 goto nosocks

echo [OK] Servidor SOCKS5 detectado en el TV Box.
echo [2/2] Iniciando interfaz virtual DecoTUN...
echo.
echo  * Asegurate de tener DESACTIVADO el Proxy manual de Windows.
echo  * Mientras esta ventana este abierta, todo el trafico TCP/UDP saldra por el TV Box.
echo  * Para detenerlo y restaurar tu red normal, presiona Ctrl+C o cerra esta ventana.
echo.

"%SINGBOX_EXE%" run -c "%CONFIG_FILE%"

echo.
echo DecoTUN detenido. Rutas restauradas.
pause
exit /b 0

:nobin
echo.
echo [ERROR] No se encontro "%SINGBOX_EXE%".
echo Ejecuta primero: powershell -ExecutionPolicy Bypass -File "%REPO_ROOT%\scripts\setup.ps1"
echo.
pause
exit /b 1

:nosocks
echo.
echo [ERROR] No se pudo conectar a 10.10.10.2:1080.
echo Verifica que el cable Ethernet este conectado y que sing-box SFA este
echo corriendo con el perfil deco-server.json en el TV Box.
echo.
pause
exit /b 1
