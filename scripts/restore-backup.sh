#!/bin/sh
# Restaura un backup de la base de datos creado por el servicio db-backup.
#
# Uso:   ./scripts/restore-backup.sh backups/pos_20260712_030000.sql.gz
#
# ADVERTENCIA: reemplaza TODOS los datos actuales por los del backup.
set -eu

BACKUP_FILE="${1:-}"
if [ -z "$BACKUP_FILE" ] || [ ! -f "$BACKUP_FILE" ]; then
    echo "Uso: $0 <archivo .sql.gz de ./backups>" >&2
    exit 1
fi

POSTGRES_USER="${POSTGRES_USER:-pos_user}"
POSTGRES_DB="${POSTGRES_DB:-pos_system}"

printf "Esto BORRARÁ los datos actuales y los reemplazará por %s. ¿Continuar? [escribe SI] " "$BACKUP_FILE"
read -r answer
[ "$answer" = "SI" ] || { echo "Cancelado."; exit 1; }

echo "Deteniendo la aplicación..."
docker compose stop api

echo "Recreando la base de datos..."
docker compose exec -T db psql -U "$POSTGRES_USER" -d postgres \
    -c "DROP DATABASE IF EXISTS \"$POSTGRES_DB\" WITH (FORCE);"
docker compose exec -T db psql -U "$POSTGRES_USER" -d postgres \
    -c "CREATE DATABASE \"$POSTGRES_DB\";"

echo "Restaurando datos..."
gunzip -c "$BACKUP_FILE" | docker compose exec -T db psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -q

echo "Levantando la aplicación..."
docker compose start api

echo "Restauración completa."
