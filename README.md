# Odoo 20 Community on Ubuntu Server

This installer builds an Odoo 20 Community instance from the official source on Ubuntu Server 24.04 LTS (Noble). It supports `arm64` and `amd64`, uses Ubuntu's Python 3.12 and PostgreSQL 16 packages, and runs Odoo as a systemd service. For PDF reports, it installs wkhtmltopdf with patched Qt.

Use the installer for a new instance. If the server already hosts Odoo, choose a new service user and unused ports. Migrating an existing database requires a separate Odoo upgrade.

## Install

On an ARM server, run `dpkg --print-architecture` and check that it returns `arm64`. Download and run the installer from an account with `sudo` access.

```bash
curl -fL https://raw.githubusercontent.com/Charliewwk/InstallScript/20.0/odoo_install.sh -o odoo_install.sh
sudo bash odoo_install.sh
```

By default, Odoo listens on `127.0.0.1:8069`. To connect from your computer, open an SSH tunnel using your server's username and hostname. Keep the tunnel open and visit `http://localhost:8069/web/database/manager` in your browser.

```bash
ssh -N -L 8069:127.0.0.1:8069 user@server
```

The installer generates a master password for the database manager. To read it on the server, run `sudo sed -n 's/^admin_passwd = //p' /etc/odoo-server.conf`. You set up the Odoo administrator account when you create the first database.

## Installation options

Set variables before `bash` in the installation command. This example makes Odoo accessible over the network on port 8070.

```bash
sudo ODOO_BIND_ADDRESS=0.0.0.0 OE_PORT=8070 bash odoo_install.sh
```

| Variable | Default | Purpose |
| --- | --- | --- |
| `OE_USER` | `odoo` | Names the system user and local PostgreSQL role. The installer also uses this name for the service and its paths. |
| `OE_PORT` | `8069` | HTTP port for Odoo. |
| `ODOO_BIND_ADDRESS` | `127.0.0.1` | Set to `0.0.0.0` to listen on all IPv4 interfaces. |
| `ODOO_WORKERS` | `0` | Number of HTTP worker processes. With one or more workers, Odoo uses a separate port for WebSocket connections. |
| `LONGPOLLING_PORT` | `8072` | Port for the gevent service when HTTP workers are enabled. |
| `INSTALL_WKHTMLTOPDF` | `True` | Installs the wkhtmltopdf package with patched Qt for the server's architecture. |
| `INSTALL_NGINX` | `False` | Enables the Nginx reverse proxy. Set `WEBSITE_NAME` and leave `ODOO_BIND_ADDRESS` set to `127.0.0.1`. |
| `WEBSITE_NAME` | empty | DNS name or IP address for the Nginx site. |
| `ENABLE_SSL` | `False` | Requests a certificate through Certbot. Enable Nginx, point a public domain at the server, and set `ADMIN_EMAIL` to your email address. |

To choose the master password yourself, set `OE_SUPERADMIN` to your password and `GENERATE_RANDOM_PASSWORD` to `False` in your copy of the script before running it.

## Verify the installation

```bash
sudo systemctl status odoo-server --no-pager
curl -fsS 'http://127.0.0.1:8069/web/health?db_server_status=1'
wkhtmltopdf --version
```

The health endpoint should return `"status": "pass"` and `"db_server_status": true`. The wkhtmltopdf version should include `with patched qt`.

With the default service user, Odoo writes its log to `/var/log/odoo/odoo-server.log` and stores its data in `/odoo/data`. Place custom modules in `/odoo/custom/addons`.

- [Odoo 20 source installation guide](https://www.odoo.com/documentation/20.0/administration/on_premise/source.html)
- [Official Odoo 20 Dockerfile for Noble, including the wkhtmltopdf package for each architecture](https://github.com/odoo/docker/blob/master/20.0/Dockerfile)
- [Odoo 19 installer branch](https://github.com/Charliewwk/InstallScript/tree/19.0)
