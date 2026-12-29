#!/bin/bash
################################################################################
# Script for installing Odoo 20 on Ubuntu 26.04 LTS
# Based on the Odoo 19 / Ubuntu 24.04 script by Yenthe Van Ginneken:
# https://github.com/Yenthe666/InstallScript
#-------------------------------------------------------------------------------
# This script will install Odoo on your Ubuntu server. It can install multiple Odoo
# instances on one server: change OE_USER, OE_PORT, GEVENT_PORT and WEBSITE_NAME for each.
#-------------------------------------------------------------------------------
# Make the file executable and run it:
#   chmod +x odoo_install.sh
#   ./odoo_install.sh
################################################################################

# Stop at the first error instead of reporting success on a broken install
set -Eeuo pipefail
trap 'echo -e "\nERROR: installation failed at line $LINENO: $BASH_COMMAND" >&2' ERR

OE_USER="odoo"
OE_HOME="/$OE_USER"
OE_HOME_EXT="$OE_HOME/${OE_USER}-server"
# Python virtual environment of this instance
OE_VENV="$OE_HOME/venv"
# Set to "True" to install wkhtmltopdf (needed for PDF reports)
INSTALL_WKHTMLTOPDF="True"
# The port this Odoo instance listens on
OE_PORT="8069"
# The port for websockets (live chat, notifications). Only used when OE_WORKERS > 0
GEVENT_PORT="8072"
# Odoo version (git branch) to install
OE_VERSION="20.0"
# Set this to "True" if you want to install the Odoo Enterprise version (requires access to github.com/odoo/enterprise)
IS_ENTERPRISE="False"
# Set this to "True" if you want to install Nginx
INSTALL_NGINX="False"
# Number of HTTP workers, only used together with Nginx. 0 = multi-threaded mode.
# Rule of thumb: 1 worker per 6 concurrent users, with a maximum of (CPU cores * 2) + 1
OE_WORKERS="2"
# Set to "True" to generate a random superadmin password, "False" to use the one in OE_SUPERADMIN
GENERATE_RANDOM_PASSWORD="True"
OE_SUPERADMIN="admin"
OE_CONFIG="${OE_USER}-server"
# Set the website name (domain), "_" matches any domain
WEBSITE_NAME="_"
# Set to "True" to enable SSL with certbot. Needs INSTALL_NGINX, a real WEBSITE_NAME and a real ADMIN_EMAIL
ENABLE_SSL="True"
# Email address to register the SSL certificate
ADMIN_EMAIL="odoo@example.com"

# wkhtmltopdf is no longer in the Ubuntu repositories. This is the patched Qt build that
# Odoo's own Docker image uses. The project is archived, "jammy" is the newest Ubuntu build.
WKHTMLTOX_VERSION="0.12.6.1-3"
WKHTMLTOX_SHA256_AMD64="4f723b2691ad8638a9df960e0421d346d7315083e3583a334f33362280ddba15"
WKHTMLTOX_SHA256_ARM64="2095f20256661ebf0983b9311168596c9d012666e21a94bc24f304db6ac69ec5"

apt_install() {
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
}

# Run a command as the Odoo system user
as_odoo() {
  sudo -H -u "$OE_USER" "$@"
}

# The Odoo user can't read the directory this script is started from (e.g. /root)
cd /

#--------------------------------------------------
# Update Server
#--------------------------------------------------
echo -e "\n---- Update Server ----"
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get upgrade -y

#--------------------------------------------------
# Install Dependencies
#--------------------------------------------------
echo -e "\n---- Installing Python 3 and build dependencies ----"
apt_install python3 python3-dev python3-venv build-essential pkg-config git curl ca-certificates openssl \
  libpq-dev libxml2-dev libxslt1-dev libldap-dev libsasl2-dev libffi-dev libssl-dev \
  libjpeg-dev libpng-dev zlib1g-dev libcairo2-dev gsfonts fonts-noto-cjk

if ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 12))'; then
  echo "Odoo 20 needs Python 3.12 or newer (Ubuntu 24.04+)." >&2
  exit 1
fi

echo -e "\n---- Installing nodeJS NPM and rtlcss for RTL support ----"
apt_install nodejs npm node-less
sudo npm install -g rtlcss

#--------------------------------------------------
# Install PostgreSQL Server
#--------------------------------------------------
# Ubuntu 26.04 ships PostgreSQL 18, Odoo 20 needs 16 or newer: no external repository needed.
echo -e "\n---- Install PostgreSQL Server ----"
apt_install postgresql
sudo systemctl enable --now postgresql
timeout 60 bash -c 'until pg_isready -q; do sleep 1; done'

echo -e "\n---- Creating the ODOO PostgreSQL User ----"
# CREATEDB (needed to create databases) but no SUPERUSER: a superuser role can run shell
# commands through 'COPY ... FROM PROGRAM'. See:
# https://www.odoo.com/documentation/20.0/administration/on_premise/deploy.html
if [ "$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = '$OE_USER'")" != "1" ]; then
  sudo -u postgres createuser -d -R -S "$OE_USER"
fi

DB_TEMPLATE="template0"
if [ "$IS_ENTERPRISE" = "True" ]; then
  # The Enterprise AI features need pgvector. Only a superuser can create that extension and
  # Odoo creates databases from template0, so we give Odoo its own template that includes it.
  echo -e "\n---- Installing pgvector ----"
  PG_MAJOR="$(($(sudo -u postgres psql -tAc 'SHOW server_version_num') / 10000))"
  apt_install "postgresql-${PG_MAJOR}-pgvector"
  DB_TEMPLATE="odoo_template"
  if [ "$(sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname = '$DB_TEMPLATE'")" != "1" ]; then
    # Same encoding and collation as Odoo uses with template0
    sudo -u postgres createdb -T template0 -E UTF8 --lc-collate=C "$DB_TEMPLATE"
  fi
  sudo -u postgres psql -v ON_ERROR_STOP=1 -d "$DB_TEMPLATE" -c "CREATE EXTENSION IF NOT EXISTS vector"
  sudo -u postgres psql -v ON_ERROR_STOP=1 -c "ALTER DATABASE $DB_TEMPLATE WITH IS_TEMPLATE true"
fi

#--------------------------------------------------
# Install Wkhtmltopdf if needed
#--------------------------------------------------
if [ "$INSTALL_WKHTMLTOPDF" = "True" ]; then
  if command -v wkhtmltopdf >/dev/null && wkhtmltopdf --version | grep -q "with patched qt"; then
    echo -e "\n---- wkhtmltopdf (patched Qt) is already installed ----"
  else
    ARCH="$(dpkg --print-architecture)"
    echo -e "\n---- Installing wkhtmltopdf $WKHTMLTOX_VERSION ($ARCH) ----"
    case "$ARCH" in
      amd64) WKHTMLTOX_SHA256="$WKHTMLTOX_SHA256_AMD64" ;;
      arm64) WKHTMLTOX_SHA256="$WKHTMLTOX_SHA256_ARM64" ;;
      *) echo "No wkhtmltopdf build for $ARCH. Set INSTALL_WKHTMLTOPDF to False and install it manually." >&2; exit 1 ;;
    esac
    WKHTMLTOX_DIR="$(mktemp -d)"
    chmod 755 "$WKHTMLTOX_DIR"
    curl -fsSL -o "$WKHTMLTOX_DIR/wkhtmltox.deb" \
      "https://github.com/wkhtmltopdf/packaging/releases/download/${WKHTMLTOX_VERSION}/wkhtmltox_${WKHTMLTOX_VERSION}.jammy_${ARCH}.deb"
    echo "$WKHTMLTOX_SHA256  $WKHTMLTOX_DIR/wkhtmltox.deb" | sha256sum -c -
    apt_install "$WKHTMLTOX_DIR/wkhtmltox.deb"
    rm -rf "$WKHTMLTOX_DIR"
  fi
else
  echo -e "\n---- Wkhtmltopdf will not be installed at the user's choice ----"
fi

#--------------------------------------------------
# Create the system user and directories
#--------------------------------------------------
echo -e "\n---- Create ODOO system user ----"
# No sudo rights: a compromised Odoo must not be able to become root
sudo adduser --system --quiet --shell=/bin/bash --home="$OE_HOME" --gecos 'ODOO' --group "$OE_USER"

echo -e "\n---- Create Log directory ----"
sudo install -d -o "$OE_USER" -g "$OE_USER" -m 750 "/var/log/$OE_USER"

echo -e "\n---- Create custom module directory ----"
as_odoo mkdir -p "$OE_HOME/custom/addons"

#--------------------------------------------------
# Install ODOO
#--------------------------------------------------
echo -e "\n==== Installing ODOO Server ===="
if [ ! -d "$OE_HOME_EXT/.git" ]; then
  as_odoo git clone --depth 1 --branch "$OE_VERSION" https://github.com/odoo/odoo "$OE_HOME_EXT"
fi

echo -e "\n---- Install python packages/requirements in $OE_VENV ----"
# A virtual environment keeps Odoo's pinned versions away from Ubuntu's own Python packages
# (used by certbot, cloud-init, ...) and lets every instance have its own versions.
as_odoo python3 -m venv "$OE_VENV"
as_odoo "$OE_VENV/bin/pip" install --upgrade pip wheel
as_odoo "$OE_VENV/bin/pip" install -r "$OE_HOME_EXT/requirements.txt"
# Not in requirements.txt: phone number validation, markdown previews and the renderer for barcodes in reports
as_odoo "$OE_VENV/bin/pip" install -c "$OE_HOME_EXT/requirements.txt" phonenumbers markdown2 rlPyCairo

ADDONS_PATH="$OE_HOME_EXT/addons,$OE_HOME/custom/addons"
if [ "$IS_ENTERPRISE" = "True" ]; then
  echo -e "\n---- Installing Odoo Enterprise ----"
  if [ ! -d "$OE_HOME/enterprise/addons/.git" ]; then
    echo "You need to be an official Odoo partner or customer with access to https://github.com/odoo/enterprise."
    echo "Log in with your GitHub username and a personal access token (GitHub does not accept passwords)."
    ATTEMPT=1
    until as_odoo git clone --depth 1 --branch "$OE_VERSION" https://github.com/odoo/enterprise "$OE_HOME/enterprise/addons"; do
      if [ "$ATTEMPT" -ge 3 ]; then
        echo "Could not clone Odoo Enterprise after $ATTEMPT attempts." >&2
        exit 1
      fi
      ATTEMPT=$((ATTEMPT + 1))
      echo "Cloning failed, please try again (attempt $ATTEMPT of 3)."
    done
  fi
  echo -e "\n---- Installing Enterprise specific libraries ----"
  as_odoo "$OE_VENV/bin/pip" install -c "$OE_HOME_EXT/requirements.txt" pdfminer.six dbfread ebaysdk firebase-admin
  # Enterprise has to come before the community addons
  ADDONS_PATH="$OE_HOME/enterprise/addons,$ADDONS_PATH"
fi

#--------------------------------------------------
# Create the configuration file
#--------------------------------------------------
if [ "$INSTALL_NGINX" = "True" ]; then
  # Only reachable through Nginx
  HTTP_INTERFACE="127.0.0.1"
  PROXY_MODE="True"
else
  # Websockets only work with workers when there is a proxy in front of Odoo
  HTTP_INTERFACE="0.0.0.0"
  PROXY_MODE="False"
  OE_WORKERS="0"
fi

if sudo test -f "/etc/${OE_CONFIG}.conf"; then
  echo -e "\n---- /etc/${OE_CONFIG}.conf already exists, leaving it untouched ----"
  OE_SUPERADMIN="(unchanged, see /etc/${OE_CONFIG}.conf)"
  # Nginx has to match the existing configuration
  OE_WORKERS="$(sudo sed -n 's/^workers *= *\([0-9]*\).*/\1/p' "/etc/${OE_CONFIG}.conf")"
  OE_WORKERS="${OE_WORKERS:-0}"
  if [ "$INSTALL_NGINX" = "True" ] && ! sudo grep -q '^proxy_mode *= *True' "/etc/${OE_CONFIG}.conf"; then
    echo "WARNING: set 'proxy_mode = True' and 'http_interface = 127.0.0.1' in /etc/${OE_CONFIG}.conf and restart Odoo."
  fi
else
  echo -e "\n---- Creating server config file ----"
  if [ "$GENERATE_RANDOM_PASSWORD" = "True" ]; then
    OE_SUPERADMIN="$(openssl rand -hex 16)"
  fi
  sudo install -o "$OE_USER" -g "$OE_USER" -m 640 /dev/null "/etc/${OE_CONFIG}.conf"
  sudo tee "/etc/${OE_CONFIG}.conf" >/dev/null <<EOF
[options]
; This is the password that allows database operations:
admin_passwd = $OE_SUPERADMIN
; Security: once your database(s) exist, uncomment this to disable the database manager
; (/web/database/*), which otherwise lets anyone list your databases.
; list_db = False
db_template = $DB_TEMPLATE
http_interface = $HTTP_INTERFACE
http_port = $OE_PORT
gevent_port = $GEVENT_PORT
workers = $OE_WORKERS
proxy_mode = $PROXY_MODE
logfile = /var/log/$OE_USER/$OE_CONFIG.log
addons_path = $ADDONS_PATH
EOF
fi

#--------------------------------------------------
# Adding ODOO as a systemd service
#--------------------------------------------------
echo -e "\n---- Creating systemd service $OE_CONFIG ----"
sudo tee "/etc/systemd/system/${OE_CONFIG}.service" >/dev/null <<EOF
[Unit]
Description=Odoo $OE_VERSION ($OE_CONFIG)
Wants=network-online.target
After=network-online.target postgresql.service

[Service]
Type=simple
User=$OE_USER
Group=$OE_USER
WorkingDirectory=$OE_HOME
ExecStart=$OE_VENV/bin/python $OE_HOME_EXT/odoo-bin --config=/etc/${OE_CONFIG}.conf
# Let the main process stop its workers
KillMode=mixed
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable "$OE_CONFIG"
sudo systemctl restart "$OE_CONFIG"

echo -e "\n---- Waiting for Odoo to respond on port $OE_PORT ----"
if ! curl -fsS --noproxy '*' --retry 30 --retry-delay 2 --retry-all-errors -o /dev/null "http://127.0.0.1:$OE_PORT/web/health" 2>/dev/null; then
  echo "Odoo does not respond. Check /var/log/$OE_USER/$OE_CONFIG.log and: sudo journalctl -u $OE_CONFIG" >&2
  exit 1
fi

#--------------------------------------------------
# Install Nginx if needed
#--------------------------------------------------
if [ "$INSTALL_NGINX" = "True" ]; then
  echo -e "\n---- Installing and setting up Nginx ----"
  apt_install nginx
  # Without workers, Odoo serves websockets on its normal port
  if [ "$OE_WORKERS" -gt 0 ]; then WEBSOCKET_PORT="$GEVENT_PORT"; else WEBSOCKET_PORT="$OE_PORT"; fi

  # Nginx refuses to start with an IPv6 listener on a server without IPv6
  LISTEN_IPV6=""
  if [ -f /proc/net/if_inet6 ]; then LISTEN_IPV6="listen [::]:80;"; fi

  # Shared by all Odoo instances on this server
  sudo tee /etc/nginx/conf.d/odoo-websocket.conf >/dev/null <<'EOF'
map $http_upgrade $odoo_connection_upgrade {
  default upgrade;
  ''      close;
}
EOF

  if [ -f "/etc/nginx/sites-available/$OE_CONFIG" ]; then
    # Certbot adds the SSL configuration to this file, so never overwrite it
    echo "/etc/nginx/sites-available/$OE_CONFIG already exists, leaving it untouched"
  else
    sudo tee "/etc/nginx/sites-available/$OE_CONFIG" >/dev/null <<EOF
server {
  listen 80;
  $LISTEN_IPV6
  server_name $WEBSITE_NAME;

  access_log /var/log/nginx/$OE_USER-access.log;
  error_log  /var/log/nginx/$OE_USER-error.log;

  # Headers for Odoo's proxy mode
  proxy_http_version 1.1;
  proxy_set_header Host \$host;
  proxy_set_header X-Forwarded-Host \$host;
  proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
  proxy_set_header X-Forwarded-Proto \$scheme;
  proxy_set_header X-Real-IP \$remote_addr;
  proxy_set_header Upgrade \$http_upgrade;
  proxy_set_header Connection \$odoo_connection_upgrade;
  add_header X-Frame-Options "SAMEORIGIN";

  proxy_buffers 16 64k;
  proxy_buffer_size 128k;
  proxy_read_timeout 900s;
  proxy_connect_timeout 900s;
  proxy_send_timeout 900s;
  proxy_redirect off;
  client_max_body_size 0;
  large_client_header_buffers 4 64k;

  gzip on;
  gzip_min_length 1100;
  gzip_types text/css text/plain text/xml application/xml application/json application/javascript image/svg+xml;
  gzip_vary on;

  location / {
    proxy_pass http://127.0.0.1:$OE_PORT;
  }

  location /websocket {
    proxy_pass http://127.0.0.1:$WEBSOCKET_PORT;
  }
}
EOF
  fi

  sudo ln -sf "/etc/nginx/sites-available/$OE_CONFIG" "/etc/nginx/sites-enabled/$OE_CONFIG"
  sudo rm -f /etc/nginx/sites-enabled/default
  sudo nginx -t
  sudo systemctl enable --now nginx
  sudo systemctl reload nginx
  echo "Done! The Nginx server is up and running. Configuration can be found at /etc/nginx/sites-available/$OE_CONFIG"
else
  echo "Nginx isn't installed due to choice of the user!"
fi

#--------------------------------------------------
# Enable ssl with certbot
#--------------------------------------------------
if [ "$INSTALL_NGINX" = "True" ] && [ "$ENABLE_SSL" = "True" ] && [ "$ADMIN_EMAIL" != "odoo@example.com" ] && [ "$WEBSITE_NAME" != "_" ]; then
  apt_install certbot python3-certbot-nginx
  sudo certbot --nginx -d "$WEBSITE_NAME" --non-interactive --agree-tos --email "$ADMIN_EMAIL" --redirect
  echo "SSL/HTTPS is enabled!"
else
  echo "SSL/HTTPS isn't enabled due to choice of the user or because of a misconfiguration!"
  if [ "$INSTALL_NGINX" = "True" ] && [ "$ENABLE_SSL" = "True" ]; then
    echo "Set WEBSITE_NAME to your real domain and ADMIN_EMAIL to your real email address."
  fi
fi

echo "-----------------------------------------------------------"
echo "Done! The Odoo server is up and running. Specifications:"
echo "Port: $OE_PORT"
echo "System user: $OE_USER"
echo "PostgreSQL user: $OE_USER"
echo "Configuration file: /etc/${OE_CONFIG}.conf"
echo "Logfile: /var/log/$OE_USER/$OE_CONFIG.log"
echo "Code location: $OE_HOME_EXT"
echo "Python virtual environment: $OE_VENV"
echo "Custom addons folder: $OE_HOME/custom/addons"
echo "Password superadmin (database): $OE_SUPERADMIN"
echo "Start Odoo service: sudo systemctl start $OE_CONFIG"
echo "Stop Odoo service: sudo systemctl stop $OE_CONFIG"
echo "Restart Odoo service: sudo systemctl restart $OE_CONFIG"
if [ "$INSTALL_NGINX" = "True" ]; then
  echo "Nginx configuration file: /etc/nginx/sites-available/$OE_CONFIG"
fi
echo "-----------------------------------------------------------"
