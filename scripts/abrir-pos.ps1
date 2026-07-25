# Abre el Sistema POS en su propia ventana de aplicación (sin barra de navegador,
# con su ícono en la barra de tareas). Si el sistema no está corriendo, lo
# arranca primero con Docker y espera a que responda.

$ErrorActionPreference = "SilentlyContinue"
$url = "http://localhost:8000"
$repo = Split-Path -Parent $PSScriptRoot

function Test-Pos {
    try {
        Invoke-RestMethod -Uri "$url/health" -TimeoutSec 2 | Out-Null
        return $true
    } catch {
        return $false
    }
}

if (-not (Test-Pos)) {
    Write-Host "El sistema no esta corriendo; arrancandolo con Docker..." -ForegroundColor Yellow
    Push-Location $repo
    docker compose up -d 2>&1 | Out-Null
    Pop-Location

    $listo = $false
    for ($i = 0; $i -lt 45; $i++) {
        Start-Sleep -Seconds 2
        if (Test-Pos) { $listo = $true; break }
    }
    if (-not $listo) {
        Write-Host "No se pudo arrancar el sistema. Abre Docker Desktop y vuelve a intentar." -ForegroundColor Red
        Write-Host "Detalle: ejecuta 'docker compose logs api' en la carpeta del sistema."
        pause
        exit 1
    }
}

# Modo aplicación: Edge viene con Windows; si no está, se intenta Chrome y,
# como último recurso, el navegador predeterminado.
$edges = @(
    "$env:ProgramFiles (x86)\Microsoft\Edge\Application\msedge.exe",
    "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
)
$chromes = @(
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "$env:ProgramFiles (x86)\Google\Chrome\Application\chrome.exe",
    "$env:LocalAppData\Google\Chrome\Application\chrome.exe"
)

$browser = ($edges + $chromes) | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($browser) {
    Start-Process $browser -ArgumentList "--app=$url", "--window-size=1280,800"
} else {
    Start-Process $url
}
