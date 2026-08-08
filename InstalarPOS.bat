@echo off
rem ===================================================================
rem  Sistema POS - Instalador unico
rem
rem  Un solo archivo. Doble clic en cualquier computador nuevo y el
rem  instalador pregunta que va a ser ese equipo:
rem
rem    [1] SERVIDOR      - la caja principal: guarda los datos, instala
rem                        Docker si falta y deja el sistema corriendo.
rem    [2] CAJA ADICIONAL- otro computador de la misma tienda: no instala
rem                        nada, solo se conecta al servidor.
rem
rem  Se puede volver a ejecutar sin peligro: conserva la configuracion.
rem
rem  Nota tecnica: este .bat lleva el instalador de PowerShell adentro
rem  (despues de la marca ':::POWERSHELL:::'). Lo extrae a una carpeta
rem  temporal y lo ejecuta. Asi todo viaja en un solo archivo.
rem ===================================================================

setlocal
title Instalador del Sistema POS

rem --- Pedir permisos de administrador (hacen falta para la regla de
rem     firewall que deja entrar a las otras cajas y para instalar Docker) ---
net session >nul 2>&1
if errorlevel 1 (
    echo Se necesitan permisos de administrador. Acepta la ventana de Windows...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

set "PS_TEMP=%TEMP%\pos-instalador.ps1"

rem --- Extraer el instalador embebido (todo lo que sigue a la marca) ---
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$lineas = Get-Content -LiteralPath '%~f0';" ^
  "$marca = ($lineas | Select-String -SimpleMatch ':::POWERSHELL:::' | Select-Object -Last 1).LineNumber;" ^
  "$lineas | Select-Object -Skip $marca | Set-Content -LiteralPath '%PS_TEMP%' -Encoding UTF8"

if not exist "%PS_TEMP%" (
    echo No se pudo preparar el instalador. Revisa que el archivo no este danado.
    pause
    exit /b 1
)

rem --- La ruta de %~dp0 termina en '\'. Entre comillas, esa barra final escapa
rem     la comilla de cierre y PowerShell recibe la ruta con un caracter '"'
rem     pegado, que Test-Path rechaza. Se quita la barra antes de pasarla. ---
set "ORIGEN=%~dp0"
if "%ORIGEN:~-1%"=="\" set "ORIGEN=%ORIGEN:~0,-1%"

powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_TEMP%" -OrigenBat "%ORIGEN%"
del "%PS_TEMP%" >nul 2>&1

echo.
pause
exit /b

:::POWERSHELL:::
# ==================================================================
#  Instalador del Sistema POS (parte PowerShell)
#  Se ejecuta desde InstalarPOS.bat; no hace falta abrirlo aparte.
# ==================================================================
param([string]$OrigenBat = "")

$ErrorActionPreference = "Stop"

# Copias antiguas del .bat pasaban la ruta con la barra final, que acababa
# metiendo una comilla dentro del valor. Se limpia por si acaso.
$OrigenBat = $OrigenBat.Trim().Trim('"').TrimEnd('\')

# De donde se bajan los ARCHIVOS DE INSTALACION cuando el instalador viaja solo
# (sin la carpeta al lado): son unos 90 KB de configuracion, sin codigo fuente.
# El programa en si viaja aparte, ya construido, en la imagen de $Imagen: por
# eso el repositorio del codigo puede seguir siendo privado.
$UrlDescarga = "https://github.com/migueleliclaude-byte/pos-system-instalador/archive/refs/heads/main.zip"
$Imagen = "ghcr.io/migueleliclaude-byte/pos-system"
$CarpetaDestino = "C:\pos-system"
$Puerto = 8000

function Escribir-Paso($texto) {
    Write-Host ""
    Write-Host "==> $texto" -ForegroundColor Cyan
}

function Escribir-Ok($texto) { Write-Host "    $texto" -ForegroundColor Green }
function Escribir-Aviso($texto) { Write-Host "    $texto" -ForegroundColor Yellow }
function Escribir-Error($texto) { Write-Host "    $texto" -ForegroundColor Red }

function New-RandomHex($bytes) {
    $buffer = New-Object byte[] $bytes
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($buffer)
    return ($buffer | ForEach-Object { $_.ToString("x2") }) -join ""
}

function Get-IPLocal {
    $ip = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object {
            $_.IPAddress -notlike "127.*" -and
            $_.IPAddress -notlike "169.254.*" -and
            $_.PrefixOrigin -ne "WellKnown"
        } |
        Sort-Object -Property SkipAsSource |
        Select-Object -First 1
    if ($ip) { return $ip.IPAddress }
    return $null
}

function Test-Servidor($direccion) {
    try {
        $r = Invoke-WebRequest -Uri "http://${direccion}:$Puerto/health" -UseBasicParsing -TimeoutSec 3
        return $r.StatusCode -eq 200
    } catch {
        return $false
    }
}

function Buscar-Servidor {
    # Recorre la red local buscando quien responda como servidor del POS.
    $ipLocal = Get-IPLocal
    if (-not $ipLocal) { return $null }
    $prefijo = ($ipLocal -split "\.")[0..2] -join "."
    Write-Host "    Buscando en $prefijo.1 - $prefijo.254 (puede tardar un minuto)..."

    $encontrados = @()
    foreach ($n in 1..254) {
        $candidato = "$prefijo.$n"
        $cliente = New-Object System.Net.Sockets.TcpClient
        try {
            $conexion = $cliente.BeginConnect($candidato, $Puerto, $null, $null)
            if ($conexion.AsyncWaitHandle.WaitOne(120, $false) -and $cliente.Connected) {
                $encontrados += $candidato
            }
        } catch {
        } finally {
            $cliente.Close()
        }
    }

    foreach ($candidato in $encontrados) {
        if (Test-Servidor $candidato) { return $candidato }
    }
    return $null
}

function New-AccesoDirecto($nombre, $destino, $carpetaTrabajo, $icono, $argumentos = "") {
    try {
        $shell = New-Object -ComObject WScript.Shell
        $ruta = Join-Path ([Environment]::GetFolderPath("Desktop")) "$nombre.lnk"
        $acceso = $shell.CreateShortcut($ruta)
        $acceso.TargetPath = $destino
        if ($argumentos) { $acceso.Arguments = $argumentos }
        if ($carpetaTrabajo) { $acceso.WorkingDirectory = $carpetaTrabajo }
        if ($icono -and (Test-Path $icono)) { $acceso.IconLocation = $icono }
        $acceso.Description = "Sistema POS"
        $acceso.Save()
        Escribir-Ok "Acceso directo '$nombre' creado en el escritorio."
        return $true
    } catch {
        Escribir-Aviso "No se pudo crear el acceso directo: $($_.Exception.Message)"
        return $false
    }
}

function Abrir-PuertoEnFirewall {
    Escribir-Paso "Abriendo el puerto $Puerto para las otras cajas de la tienda..."
    try {
        $regla = Get-NetFirewallRule -DisplayName "Sistema POS ($Puerto)" -ErrorAction SilentlyContinue
        if ($regla) {
            Escribir-Ok "La regla de firewall ya existia."
            return
        }
        New-NetFirewallRule -DisplayName "Sistema POS ($Puerto)" `
            -Direction Inbound -Protocol TCP -LocalPort $Puerto `
            -Action Allow -Profile Private, Domain | Out-Null
        Escribir-Ok "Firewall configurado (solo redes privadas: la de tu tienda)."
    } catch {
        Escribir-Aviso "No se pudo configurar el firewall automaticamente."
        Escribir-Aviso "Si las otras cajas no conectan, permite el puerto $Puerto a mano."
    }
}

# ------------------------------------------------------------------
#  Menu
# ------------------------------------------------------------------
Clear-Host
Write-Host "=================================================" -ForegroundColor Green
Write-Host "         Sistema POS - Instalador" -ForegroundColor Green
Write-Host "=================================================" -ForegroundColor Green
Write-Host ""
Write-Host "  Que va a ser ESTE computador?"
Write-Host ""
Write-Host "   [1] SERVIDOR" -ForegroundColor White
Write-Host "       La caja principal. Guarda los productos, las ventas"
Write-Host "       y la plata. Solo UNO por tienda."
Write-Host ""
Write-Host "   [2] CAJA ADICIONAL" -ForegroundColor White
Write-Host "       Otra caja de la misma tienda. Se conecta al servidor."
Write-Host "       No instala nada pesado: toma menos de un minuto."
Write-Host ""

$opcion = ""
while ($opcion -ne "1" -and $opcion -ne "2") {
    $opcion = (Read-Host "  Escribe 1 o 2 y presiona Enter").Trim()
}

# ==================================================================
#  OPCION 2: CAJA ADICIONAL
# ==================================================================
if ($opcion -eq "2") {
    Escribir-Paso "Conectando esta caja al servidor de la tienda"
    Write-Host "    En el servidor, el instalador mostro una direccion como 192.168.1.50"
    Write-Host "    Si no la tienes a mano, deja el campo vacio y la busco sola."
    Write-Host ""

    $servidor = ""
    while (-not $servidor) {
        $respuesta = (Read-Host "  Direccion del servidor (Enter para buscarla)").Trim()

        if ($respuesta) {
            Write-Host "    Probando $respuesta ..."
            if (Test-Servidor $respuesta) {
                $servidor = $respuesta
            } else {
                Escribir-Error "No responde. Revisa que el servidor este encendido y con el POS abierto."
                Escribir-Aviso "Verifica tambien que ambos equipos esten en la misma red (mismo wifi/cable)."
            }
        } else {
            $encontrado = Buscar-Servidor
            if ($encontrado) {
                Escribir-Ok "Servidor encontrado en $encontrado"
                $servidor = $encontrado
            } else {
                Escribir-Error "No encontre el servidor en esta red."
                Escribir-Aviso "Enciende el servidor, abre el Sistema POS alli, y vuelve a intentar."
                Escribir-Aviso "O escribe la direccion a mano si la conoces."
            }
        }
    }

    $url = "http://${servidor}:$Puerto"

    # Lanzador propio de esta caja: abre el POS en ventana de aplicacion.
    $carpetaCaja = Join-Path $env:LOCALAPPDATA "SistemaPOS"
    New-Item -ItemType Directory -Force -Path $carpetaCaja | Out-Null
    $lanzador = Join-Path $carpetaCaja "abrir-pos-caja.ps1"

    @"
# Abre el Sistema POS de la tienda en su propia ventana de aplicacion.
# Generado por el instalador para esta caja. Servidor: $servidor
`$url = "$url"

try {
    Invoke-RestMethod -Uri "`$url/health" -TimeoutSec 3 | Out-Null
} catch {
    Write-Host "No se puede conectar con el servidor de la tienda (`$url)." -ForegroundColor Red
    Write-Host ""
    Write-Host "Revisa que:" -ForegroundColor Yellow
    Write-Host "  1. El computador servidor este encendido."
    Write-Host "  2. El Sistema POS este abierto alla."
    Write-Host "  3. Esta caja este en la misma red (mismo wifi o cable)."
    Write-Host ""
    Write-Host "Si el servidor cambio de direccion, vuelve a ejecutar InstalarPOS.bat."
    pause
    exit 1
}

`$edges = @(
    "`$env:ProgramFiles (x86)\Microsoft\Edge\Application\msedge.exe",
    "`$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
)
`$chromes = @(
    "`$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "`$env:ProgramFiles (x86)\Google\Chrome\Application\chrome.exe",
    "`$env:LocalAppData\Google\Chrome\Application\chrome.exe"
)
`$navegador = (`$edges + `$chromes) | Where-Object { Test-Path `$_ } | Select-Object -First 1
if (`$navegador) {
    Start-Process `$navegador -ArgumentList "--app=`$url", "--window-size=1280,800"
} else {
    Start-Process `$url
}
"@ | Set-Content -LiteralPath $lanzador -Encoding UTF8

    $lanzadorBat = Join-Path $carpetaCaja "SistemaPOS.bat"
    @"
@echo off
rem Sistema POS - abre el programa conectandose al servidor $servidor
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0abrir-pos-caja.ps1"
"@ | Set-Content -LiteralPath $lanzadorBat -Encoding ASCII

    # El icono viaja con el proyecto; si el instalador va solo, no pasa nada.
    $icono = if ($OrigenBat) { Join-Path $OrigenBat "scripts\pos.ico" } else { "" }
    New-AccesoDirecto "Sistema POS" $lanzadorBat $carpetaCaja $icono | Out-Null

    Write-Host ""
    Write-Host "=================================================" -ForegroundColor Green
    Write-Host "   Caja lista" -ForegroundColor Green
    Write-Host "=================================================" -ForegroundColor Green
    Write-Host ""
    Write-Host "  Servidor:       $servidor"
    Write-Host "  Para trabajar:  doble clic en 'Sistema POS' (escritorio)"
    Write-Host ""
    Write-Host "  Esta caja usa su propio usuario: pidele al administrador"
    Write-Host "  que le cree uno en Admin -> Usuarios si aun no lo tiene."
    Write-Host ""
    Write-Host "  Al abrir el turno, ponle nombre a esta caja (ej: 'Caja 2')."
    Write-Host "  Asi el cuadre dice en que caja falto o sobro plata."
    Write-Host ""
    Start-Process $lanzadorBat
    exit 0
}

# ==================================================================
#  OPCION 1: SERVIDOR
# ==================================================================
Escribir-Paso "Instalando el SERVIDOR del Sistema POS"

# --- 1. Ubicar (o traer) los archivos del sistema ---
$proyecto = $null
if ($OrigenBat -and (Test-Path (Join-Path $OrigenBat "docker-compose.yml"))) {
    $proyecto = (Resolve-Path $OrigenBat).Path
    Escribir-Ok "Usando los archivos que estan junto a este instalador."
} elseif (Test-Path (Join-Path $CarpetaDestino "docker-compose.yml")) {
    $proyecto = $CarpetaDestino
    Escribir-Ok "Ya habia una instalacion en $CarpetaDestino (se conserva)."
} else {
    Escribir-Paso "Descargando los archivos de instalacion (unos 90 KB)..."
    $zip = Join-Path $env:TEMP "pos-instalador.zip"
    try {
        Invoke-WebRequest -Uri $UrlDescarga -OutFile $zip -UseBasicParsing
        $temporal = Join-Path $env:TEMP "pos-extraido"
        if (Test-Path $temporal) { Remove-Item $temporal -Recurse -Force }
        Expand-Archive -LiteralPath $zip -DestinationPath $temporal -Force

        # El ZIP trae una carpeta contenedora; se busca el compose adentro.
        $compose = Get-ChildItem -Path $temporal -Filter "docker-compose.yml" -Recurse |
            Select-Object -First 1
        if (-not $compose) { throw "el archivo descargado no trae el sistema" }

        New-Item -ItemType Directory -Force -Path $CarpetaDestino | Out-Null
        Copy-Item -Path (Join-Path $compose.DirectoryName "*") -Destination $CarpetaDestino -Recurse -Force
        $proyecto = $CarpetaDestino
        Escribir-Ok "Archivos listos en $CarpetaDestino"
        Escribir-Ok "El programa se descarga aparte, ya construido (no hay que compilar)."
    } catch {
        Escribir-Error "No se pudieron descargar los archivos de instalacion."
        Escribir-Error "Detalle: $($_.Exception.Message)"
        Write-Host ""
        Escribir-Aviso "Revisa que este computador tenga internet."
        Escribir-Aviso "Si no lo tiene: copia la carpeta del Sistema POS en una USB y"
        Escribir-Aviso "ejecuta InstalarPOS.bat desde ADENTRO de esa carpeta."
        exit 1
    }
}

Set-Location $proyecto

# --- 2. Docker ---
Escribir-Paso "Verificando Docker (el motor que hace funcionar el sistema)..."
$dockerCmd = Get-Command docker -ErrorAction SilentlyContinue
if (-not $dockerCmd) {
    Escribir-Aviso "Docker no esta instalado. Se instalara automaticamente."
    $winget = Get-Command winget -ErrorAction SilentlyContinue
    if ($winget) {
        Write-Host "    Instalando Docker Desktop (esto tarda varios minutos)..."
        winget install -e --id Docker.DockerDesktop --accept-package-agreements --accept-source-agreements
        Write-Host ""
        Escribir-Aviso "Docker Desktop quedo instalado."
        Escribir-Aviso "REINICIA el computador y vuelve a ejecutar InstalarPOS.bat."
        Escribir-Aviso "(Docker necesita el reinicio para terminar de configurarse.)"
        exit 0
    } else {
        Escribir-Error "Este Windows no trae 'winget' para instalar Docker solo."
        Escribir-Aviso "Se abrira la pagina de descarga: instala Docker Desktop,"
        Escribir-Aviso "reinicia, y vuelve a ejecutar este instalador."
        Start-Process "https://www.docker.com/products/docker-desktop/"
        exit 1
    }
}

docker info *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Host "    Docker esta instalado pero apagado. Arrancandolo..."
    $rutaDesktop = Join-Path $Env:ProgramFiles "Docker\Docker\Docker Desktop.exe"
    if (Test-Path $rutaDesktop) {
        Start-Process $rutaDesktop
        Write-Host "    Esperando a que Docker arranque (hasta 2 minutos)..."
        $listo = $false
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Seconds 2
            docker info *> $null
            if ($LASTEXITCODE -eq 0) { $listo = $true; break }
        }
        if (-not $listo) {
            Escribir-Error "Docker no arranco a tiempo."
            Escribir-Aviso "Abrelo a mano (icono de la ballena), espera a que diga 'running'"
            Escribir-Aviso "y vuelve a ejecutar este instalador."
            exit 1
        }
    } else {
        Escribir-Error "Abre Docker Desktop a mano y vuelve a ejecutar el instalador."
        exit 1
    }
}
Escribir-Ok "Docker funcionando."

# --- 3. Configuracion ---
if (Test-Path ".env") {
    Escribir-Paso "Ya existe una configuracion: se conserva tal cual."
} else {
    Escribir-Paso "Configuracion inicial"
    Write-Host "    Crea la cuenta del administrador (la que manda en el sistema):"
    Write-Host ""

    $adminUser = (Read-Host "  Usuario del administrador [admin]").Trim()
    if (-not $adminUser) { $adminUser = "admin" }

    $adminPass = ""
    while ($adminPass.Length -lt 8) {
        $adminPass = Read-Host "  Contrasena (minimo 8 caracteres)"
        if ($adminPass.Length -lt 8) {
            Escribir-Aviso "Muy corta: usa al menos 8 caracteres."
        }
    }

    $secretKey = New-RandomHex 32
    $dbPassword = New-RandomHex 16

    @"
# Generado por el instalador del Sistema POS
POSTGRES_USER=pos_user
POSTGRES_PASSWORD=$dbPassword
POSTGRES_DB=pos_system
POSTGRES_PORT=5432
DATABASE_URL=postgresql+asyncpg://pos_user:$dbPassword@localhost:5432/pos_system

SECRET_KEY=$secretKey
ALGORITHM=HS256
ACCESS_TOKEN_EXPIRE_MINUTES=60

ENVIRONMENT=production
APP_PORT=8000

# Zona horaria del negocio: define a que hora corta el dia en los reportes.
REPORT_TIMEZONE=America/Bogota

INITIAL_ADMIN_USERNAME=$adminUser
INITIAL_ADMIN_PASSWORD=$adminPass
INITIAL_ADMIN_FULL_NAME=Administrador
"@ | Set-Content -LiteralPath (Join-Path $proyecto ".env") -Encoding UTF8

    Escribir-Ok "Configuracion creada con claves aleatorias seguras."
}

# --- 4. Puerto libre ---
$contenedores = docker compose ps -q 2>$null
if (-not $contenedores) {
    $ocupado = Get-NetTCPConnection -LocalPort $Puerto -State Listen -ErrorAction SilentlyContinue
    if ($ocupado) {
        Escribir-Error "El puerto $Puerto ya lo usa otro programa (u otra copia del POS)."
        Escribir-Aviso "Cierra ese programa y vuelve a ejecutar el instalador."
        exit 1
    }
}

# --- 5. Arrancar ---
# Si al lado esta el codigo fuente (Dockerfile), se construye la imagen aqui —
# es el caso de la maquina de desarrollo. En una tienda no hay codigo fuente:
# la imagen ya viene construida y solo se descarga, que es mucho mas rapido.
if (Test-Path (Join-Path $proyecto "Dockerfile")) {
    Escribir-Paso "Construyendo el sistema desde el codigo fuente (tarda unos minutos)..."
    docker compose up -d --build
} else {
    Escribir-Paso "Descargando el programa ya construido..."
    docker compose pull
    if ($LASTEXITCODE -ne 0) {
        Escribir-Error "No se pudo descargar el programa desde $Imagen"
        Write-Host ""
        Escribir-Aviso "Puede ser que el equipo no tenga internet, o que la imagen"
        Escribir-Aviso "todavia no este publicada como publica en GitHub."
        exit 1
    }
    Escribir-Paso "Arrancando el sistema..."
    docker compose up -d
}
if ($LASTEXITCODE -ne 0) {
    Escribir-Error "Fallo el arranque. Revisa los mensajes de arriba."
    exit 1
}

Escribir-Paso "Esperando a que el sistema responda..."
$sano = $false
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Seconds 2
    if (Test-Servidor "localhost") { $sano = $true; break }
}
if (-not $sano) {
    Escribir-Error "El sistema no respondio a tiempo."
    Escribir-Aviso "Mira que paso con:  docker compose logs api"
    exit 1
}
Escribir-Ok "Sistema arriba."

# --- 6. Firewall para las demas cajas ---
Abrir-PuertoEnFirewall

# --- 7. Acceso directo ---
$icono = Join-Path $proyecto "scripts\pos.ico"
New-AccesoDirecto "Sistema POS" (Join-Path $proyecto "SistemaPOS.bat") $proyecto $icono | Out-Null

# --- 8. Resumen ---
$ipServidor = Get-IPLocal
$envLines = Get-Content ".env"
$usuarioAdmin = ($envLines | Where-Object { $_ -match "^INITIAL_ADMIN_USERNAME=" }) -replace "^INITIAL_ADMIN_USERNAME=", ""

Write-Host ""
Write-Host "=================================================" -ForegroundColor Green
Write-Host "   Servidor listo" -ForegroundColor Green
Write-Host "=================================================" -ForegroundColor Green
Write-Host ""
Write-Host "  Para trabajar:   doble clic en 'Sistema POS' (escritorio)"
Write-Host "  Usuario admin:   $usuarioAdmin"
Write-Host "  Carpeta:         $proyecto"
Write-Host "  Backups:         $proyecto\backups (automaticos cada 24h)"
Write-Host ""
if ($ipServidor) {
    Write-Host "  ---------------------------------------------" -ForegroundColor Yellow
    Write-Host "   ANOTA ESTA DIRECCION:  $ipServidor" -ForegroundColor Yellow
    Write-Host "  ---------------------------------------------" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Para agregar otra caja a la tienda:"
    Write-Host "    1. Lleva InstalarPOS.bat al otro computador."
    Write-Host "    2. Doble clic y elige la opcion [2] CAJA ADICIONAL."
    Write-Host "    3. Escribe la direccion $ipServidor (o deja que la busque sola)."
    Write-Host ""
    Escribir-Aviso "Consejo: pidele a quien maneja el internet que le fije esta"
    Escribir-Aviso "direccion a este computador (IP fija), para que no cambie sola."
} else {
    Escribir-Aviso "No pude leer la direccion de red de este equipo."
    Escribir-Aviso "Para verla: abre una consola y escribe  ipconfig"
}
Write-Host ""
Start-Process (Join-Path $proyecto "SistemaPOS.bat")
