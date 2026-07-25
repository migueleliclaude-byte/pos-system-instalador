@echo off
rem Sistema POS — doble clic para abrir el programa en su propia ventana.
rem Arranca el sistema con Docker si no esta corriendo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\abrir-pos.ps1"
