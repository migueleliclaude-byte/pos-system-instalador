#!/bin/sh
# Instalador del Sistema POS (Linux / macOS).
# Uso: ./instalar.sh
set -eu

cd "$(dirname "$0")"

step() { printf '\n\033[36m==> %s\033[0m\n' "$1"; }
ok() { printf '\033[32m%s\033[0m\n' "$1"; }
fail() { printf '\033[31m%s\033[0m\n' "$1" >&2; exit 1; }

printf '\033[32m=============================================\n'
printf '        Instalador del Sistema POS\n'
printf '=============================================\033[0m\n'

# --- 0. Que va a ser este computador ---
echo ""
echo "  ¿Qué va a ser ESTE computador?"
echo ""
echo "   [1] SERVIDOR — la caja principal: guarda los datos. Solo uno por tienda."
echo "   [2] CAJA ADICIONAL — otra caja de la misma tienda: se conecta al servidor."
echo ""
MODO=""
while [ "$MODO" != "1" ] && [ "$MODO" != "2" ]; do
    printf '  Escribe 1 o 2 y presiona Enter: '
    read -r MODO
done

if [ "$MODO" = "2" ]; then
    step "Conectando esta caja al servidor de la tienda"
    echo "  En el servidor, el instalador mostró una dirección como 192.168.1.50"
    SERVIDOR=""
    while [ -z "$SERVIDOR" ]; do
        printf '  Dirección del servidor: '
        read -r RESPUESTA
        if [ -n "$RESPUESTA" ] && curl -fsS "http://$RESPUESTA:8000/health" >/dev/null 2>&1; then
            SERVIDOR="$RESPUESTA"
        else
            printf '\033[31m  No responde. Revisa que el servidor esté encendido, con el POS abierto,\n  y que ambos equipos estén en la misma red.\033[0m\n'
        fi
    done

    URL="http://$SERVIDOR:8000"
    cat > SistemaPOS-caja.sh <<EOF
#!/bin/sh
# Abre el Sistema POS conectándose al servidor de la tienda ($SERVIDOR).
# Generado por el instalador para esta caja.
URL="$URL"
if ! curl -fsS "\$URL/health" >/dev/null 2>&1; then
    echo "No se puede conectar con el servidor de la tienda (\$URL)."
    echo "Revisa que esté encendido, con el POS abierto, y en la misma red."
    exit 1
fi
for NAVEGADOR in google-chrome chromium microsoft-edge; do
    if command -v "\$NAVEGADOR" >/dev/null 2>&1; then
        exec "\$NAVEGADOR" --app="\$URL" --window-size=1280,800
    fi
done
xdg-open "\$URL" 2>/dev/null || open "\$URL"
EOF
    chmod +x SistemaPOS-caja.sh

    printf '\n\033[32m=============================================\n'
    printf '   Caja lista\n'
    printf '=============================================\033[0m\n\n'
    echo "  Servidor:       $SERVIDOR"
    echo "  Para trabajar:  ./SistemaPOS-caja.sh"
    echo ""
    echo "  Esta caja usa su propio usuario: pídele al administrador que lo cree"
    echo "  en Admin → Usuarios. Al abrir el turno, ponle nombre a esta caja"
    echo "  (ej: 'Caja 2') para saber en cuál faltó o sobró plata."
    exit 0
fi

# --- 1. Verificar Docker ---
step "Verificando Docker..."
command -v docker >/dev/null 2>&1 || fail "Docker no está instalado. Instálalo desde https://docs.docker.com/engine/install/ y vuelve a ejecutar."
docker info >/dev/null 2>&1 || fail "Docker está instalado pero no está corriendo (o tu usuario no tiene permisos). Arranca el servicio y vuelve a ejecutar."
docker compose version >/dev/null 2>&1 || fail "Docker Compose no está disponible. Instala el plugin de compose y vuelve a ejecutar."
ok "Docker OK."

# --- 2. Configuración (.env) ---
if [ -f .env ]; then
    step "Ya existe una configuración (.env) — se conserva."
else
    step "Configuración inicial"
    echo "Crea la cuenta del administrador del sistema:"

    printf '  Usuario del administrador [admin]: '
    read -r ADMIN_USER
    [ -n "$ADMIN_USER" ] || ADMIN_USER="admin"

    while true; do
        printf '  Contraseña del administrador (mínimo 8 caracteres): '
        read -r ADMIN_PASS
        [ "${#ADMIN_PASS}" -ge 8 ] && break
        printf '\033[33m  La contraseña debe tener al menos 8 caracteres.\033[0m\n'
    done

    SECRET_KEY="$(openssl rand -hex 32 2>/dev/null || head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    DB_PASSWORD="$(openssl rand -hex 16 2>/dev/null || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"

    cat > .env <<EOF
# Generado por el instalador del Sistema POS
POSTGRES_USER=pos_user
POSTGRES_PASSWORD=$DB_PASSWORD
POSTGRES_DB=pos_system
POSTGRES_PORT=5432
DATABASE_URL=postgresql+asyncpg://pos_user:$DB_PASSWORD@localhost:5432/pos_system

SECRET_KEY=$SECRET_KEY
ALGORITHM=HS256
ACCESS_TOKEN_EXPIRE_MINUTES=60

ENVIRONMENT=production
APP_PORT=8000

# Zona horaria del negocio: define a qué hora corta el día en los reportes.
REPORT_TIMEZONE=America/Bogota

INITIAL_ADMIN_USERNAME=$ADMIN_USER
INITIAL_ADMIN_PASSWORD=$ADMIN_PASS
INITIAL_ADMIN_FULL_NAME=Administrador
EOF
    ok "Configuración creada con claves aleatorias seguras."
fi

# --- 3. Levantar el sistema ---
# Con el código fuente al lado (Dockerfile) se construye aquí — es la máquina de
# desarrollo. En una tienda no hay código: la imagen ya viene construida y solo
# se descarga, que es mucho más rápido.
if [ -f Dockerfile ]; then
    step "Construyendo el sistema desde el código fuente (tarda unos minutos)..."
    docker compose up -d --build
else
    step "Descargando el programa ya construido..."
    docker compose pull || fail "No se pudo descargar el programa. ¿Hay internet? ¿La imagen ya está publicada como pública?"
    step "Arrancando el sistema..."
    docker compose up -d
fi

# --- 4. Esperar a que responda ---
step "Esperando a que el sistema esté listo..."
HEALTHY=""
i=0
while [ $i -lt 60 ]; do
    sleep 2
    if curl -fsS http://localhost:8000/health >/dev/null 2>&1; then
        HEALTHY=1
        break
    fi
    i=$((i + 1))
done
[ -n "$HEALTHY" ] || fail "El sistema no respondió a tiempo. Revisa los registros con: docker compose logs api"

# --- 5. Verificar que el admin puede entrar ---
ADMIN_USER_CHECK="$(grep '^INITIAL_ADMIN_USERNAME=' .env | cut -d= -f2-)"
ADMIN_PASS_CHECK="$(grep '^INITIAL_ADMIN_PASSWORD=' .env | cut -d= -f2-)"
if curl -fsS -X POST http://localhost:8000/api/v1/auth/login \
    -H "Content-Type: application/json" \
    -d "{\"username\":\"$ADMIN_USER_CHECK\",\"password\":\"$ADMIN_PASS_CHECK\"}" >/dev/null 2>&1; then
    ok "Cuenta de administrador verificada."
else
    printf '\033[33mADVERTENCIA: el sistema arrancó pero el login del administrador falló.\nRevisa los registros con: docker compose logs api\033[0m\n'
fi

# --- 6. Listo ---
printf '\n\033[32m=============================================\n'
printf '   Instalación completa\n'
printf '=============================================\033[0m\n\n'
echo "  Dirección:      http://localhost:8000"
echo "  Usuario admin:  $ADMIN_USER_CHECK"
echo "  Backups:        carpeta 'backups' (automáticos cada 24h)"
echo ""
echo "  Para detenerlo:  docker compose stop"
echo "  Para arrancarlo: docker compose start"
echo ""
IP_SERVIDOR="$(hostname -I 2>/dev/null | awk '{print $1}')"
if [ -n "$IP_SERVIDOR" ]; then
    printf '\033[33m  ---------------------------------------------\n'
    printf '   ANOTA ESTA DIRECCIÓN:  %s\n' "$IP_SERVIDOR"
    printf '  ---------------------------------------------\033[0m\n\n'
    echo "  Para agregar otra caja: lleva el instalador a ese computador,"
    echo "  ejecútalo y elige la opción [2], con la dirección $IP_SERVIDOR."
fi
