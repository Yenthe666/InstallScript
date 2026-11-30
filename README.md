# Odoo 20 Community en Ubuntu Server

Esta rama instala Odoo 20 Community desde el código oficial en Ubuntu Server 24.04 LTS (Noble), en `arm64` o `amd64`. Usa Python 3.12 y PostgreSQL 16 de Ubuntu, habilita un servicio de systemd e instala wkhtmltopdf con Qt parcheado para los informes PDF.

El instalador está pensado para una instancia nueva. Si ya hay otra instancia en el servidor, elige un usuario y puertos libres. Para migrar una base existente se requiere un proceso de actualización de Odoo.

## Instalar

Comprueba que `dpkg --print-architecture` muestre `arm64` en el servidor ARM. Descarga y ejecuta el script con un usuario que tenga acceso a `sudo`.

```bash
curl -fL https://raw.githubusercontent.com/Charliewwk/InstallScript/20.0/odoo_install.sh -o odoo_install.sh
sudo bash odoo_install.sh
```

Odoo escucha en `127.0.0.1:8069` por defecto. Para abrirlo desde tu computadora, inicia un túnel SSH y luego entra en `http://localhost:8069/web/database/manager`.

```bash
ssh -N -L 8069:127.0.0.1:8069 usuario@servidor
```

El instalador genera una contraseña maestra para el administrador de bases de datos. Para consultarla en el servidor, usa `sudo sed -n 's/^admin_passwd = //p' /etc/odoo-server.conf`. La cuenta de administrador de Odoo se configura al crear la primera base.

## Opciones

Pasa las opciones antes de `bash` en la orden de instalación. Por ejemplo, para habilitar el acceso directo por la red y usar el puerto 8070:

```bash
sudo ODOO_BIND_ADDRESS=0.0.0.0 OE_PORT=8070 bash odoo_install.sh
```

| Variable | Predeterminado | Uso |
| --- | --- | --- |
| `OE_USER` | `odoo` | Usuario del servicio y rol local de PostgreSQL. También define los nombres del servicio y de sus rutas. |
| `OE_PORT` | `8069` | Puerto HTTP de Odoo. |
| `ODOO_BIND_ADDRESS` | `127.0.0.1` | Usa `0.0.0.0` para escuchar en todas las interfaces IPv4. |
| `ODOO_WORKERS` | `0` | Número de procesos HTTP. Con un valor mayor que cero, Odoo usa un puerto separado para WebSocket. |
| `LONGPOLLING_PORT` | `8072` | Puerto gevent de Odoo cuando hay procesos HTTP. |
| `INSTALL_WKHTMLTOPDF` | `True` | Instala el paquete con Qt parcheado para la arquitectura del servidor. |
| `INSTALL_NGINX` | `False` | Habilita el proxy inverso. Requiere `WEBSITE_NAME` y el bind local. |
| `WEBSITE_NAME` | vacío | Nombre DNS o IP para el sitio Nginx. |
| `ENABLE_SSL` | `False` | Obtiene un certificado con Certbot. Requiere Nginx, un dominio público que apunte al servidor y un correo en `ADMIN_EMAIL`. |

Para definir la contraseña maestra manualmente, edita `OE_SUPERADMIN` y fija `GENERATE_RANDOM_PASSWORD` en `False` en tu copia del script antes de ejecutarlo.

## Verificar

```bash
sudo systemctl status odoo-server --no-pager
curl -fsS 'http://127.0.0.1:8069/web/health?db_server_status=1'
wkhtmltopdf --version
```

El endpoint debe devolver `"status": "pass"` y `"db_server_status": true`. La versión de wkhtmltopdf debe mostrar `with patched qt`. El registro de Odoo queda en `/var/log/odoo/odoo-server.log`, los módulos propios van en `/odoo/custom/addons` y los datos de Odoo quedan en `/odoo/data`.

- [Instalación desde código fuente en Odoo 20](https://www.odoo.com/documentation/20.0/administration/on_premise/source.html)
- [Imagen oficial de Odoo 20 para Noble y selección de wkhtmltopdf por arquitectura](https://github.com/odoo/docker/blob/master/20.0/Dockerfile)
- [Rama del instalador para Odoo 19](https://github.com/Charliewwk/InstallScript/tree/19.0)
