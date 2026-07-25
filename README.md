# Sistema POS — Instalador

Punto de venta para tiendas: ventas con IVA, inventario, caja por turno con
cuadre, cartera (fiado), devoluciones y reportes. Funciona con **varias cajas
en la misma tienda**.

Este repositorio contiene **solo lo necesario para instalar**. El programa se
descarga ya listo, no hay que compilar nada.

## Instalar (Windows)

1. Descarga este repositorio como ZIP (botón verde **Code → Download ZIP**) y
   extráelo donde quieras.
2. Doble clic en **`InstalarPOS.bat`**.
3. Elige qué va a ser ese computador:

| Opción | Para qué | Cuánto tarda |
|---|---|---|
| **[1] Servidor** | La caja principal: guarda productos, ventas y plata. **Uno solo por tienda.** | Unos minutos (instala Docker si falta) |
| **[2] Caja adicional** | Otra caja de la misma tienda. No instala nada pesado. | Menos de un minuto |

El instalador del servidor te pide usuario y contraseña de administrador, deja
todo corriendo y **te muestra la dirección del servidor** (algo como
`192.168.1.50`). Anótala: es lo único que necesitan las demás cajas.

Para agregar una caja: lleva el mismo `InstalarPOS.bat` al otro computador,
elige la opción 2 y escribe esa dirección (o deja que la busque sola en la red).

## Instalar (Linux / macOS)

Abre una terminal en la carpeta y ejecuta `./instalar.sh`. Tiene el mismo menú.

## Cómo funcionan varias cajas

Un computador hace de **servidor** (el que guarda todo) y las demás son
navegadores que se conectan a él por la red de la tienda.

Todas comparten **inventario, precios, clientes, cartera y reportes al
instante**: lo que se vende en una caja descuenta stock para todas, y lo que se
fía en una se puede cobrar en otra. Lo único propio de cada cajero es su turno
de caja, que cuadra solo con la plata de su cajón.

> Las cajas y el servidor deben estar en la misma red. Si el servidor se apaga,
> las demás cajas no pueden vender: conviene que sea el equipo más estable de
> la tienda, con dirección IP fija.

## Copias de seguridad

El sistema guarda un respaldo comprimido de la base de datos en la carpeta
`backups/` cada 24 horas y conserva los últimos 30. Para restaurar uno
(reemplaza TODOS los datos actuales):

```
./scripts/restore-backup.sh backups/pos_AAAAMMDD_HHMMSS.sql.gz
```

Conviene copiar la carpeta `backups/` a otro disco o a la nube de vez en
cuando: un respaldo en el mismo disco no protege contra una falla del disco.

## Actualizar a una versión nueva

En la carpeta del servidor:

```
docker compose pull
docker compose up -d
```

Los datos se conservan y las actualizaciones de la base se aplican solas.
