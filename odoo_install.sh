#!/bin/bash
# Install Odoo 20 Community from source on Ubuntu Server 24.04 LTS.
# Based on the installer by Yenthe Van Ginneken.

set -Eeuo pipefail
trap 'printf "Installation failed at line %s. See the error above.\n" "$LINENO" >&2' ERR

OE_VERSION="20.0"
OE_USER="${OE_USER:-odoo}"
OE_PORT="${OE_PORT:-8069}"
OE_HOME="/$OE_USER"
OE_HOME_EXT="$OE_HOME/${OE_USER}-server"
OE_CONFIG="${OE_USER}-server"
OE_SUPERADMIN="${OE_SUPERADMIN:-}"
GENERATE_RANDOM_PASSWORD="${GENERATE_RANDOM_PASSWORD:-True}"
ODOO_BIND_ADDRESS="${ODOO_BIND_ADDRESS:-127.0.0.1}"
ODOO_WORKERS="${ODOO_WORKERS:-0}"
LONGPOLLING_PORT="${LONGPOLLING_PORT:-8072}"
INSTALL_WKHTMLTOPDF="${INSTALL_WKHTMLTOPDF:-True}"
INSTALL_NGINX="${INSTALL_NGINX:-False}"
ENABLE_SSL="${ENABLE_SSL:-False}"
WEBSITE_NAME="${WEBSITE_NAME:-}"
ADMIN_EMAIL="${ADMIN_EMAIL:-}"

config_file="/etc/$OE_CONFIG.conf"
service_file="/etc/systemd/system/$OE_CONFIG.service"
nginx_site="/etc/nginx/sites-available/$OE_CONFIG"
nginx_enabled_site="/etc/nginx/sites-enabled/$OE_CONFIG"

die() {
    printf '%s\n' "$*" >&2
    exit 1
}

validate_port() {
    [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 )) ||
        die "Invalid port: $1"
}

[[ $EUID -eq 0 ]] || die "Run this installer with sudo."
source /etc/os-release
[[ ${ID:-} == ubuntu && ${VERSION_CODENAME:-} == noble && ${VERSION_ID:-} == 24.04 ]] ||
    die "This installer requires Ubuntu 24.04 LTS (Noble)."
arch=$(dpkg --print-architecture)
case "$arch" in
    arm64) wkhtml_sha1=90f6e69896d51ef77339d3f3a20f8582bdf496cc ;;
    amd64) wkhtml_sha1=967390a759707337b46d1c02452e2bb6b2dc6d59 ;;
    *) die "Unsupported architecture: $arch. Use arm64 or amd64." ;;
esac
[[ $(ps -p 1 -o comm=) == systemd ]] || die "This installer requires systemd."

[[ $OE_USER =~ ^[a-z_][a-z0-9_-]{0,25}$ ]] || die "Invalid OE_USER: $OE_USER"
validate_port "$OE_PORT"
validate_port "$LONGPOLLING_PORT"
[[ $ODOO_WORKERS =~ ^(0|[1-9][0-9]*)$ ]] || die "ODOO_WORKERS must be a non-negative integer."
[[ $ODOO_BIND_ADDRESS == 127.0.0.1 || $ODOO_BIND_ADDRESS == 0.0.0.0 ]] ||
    die "ODOO_BIND_ADDRESS must be 127.0.0.1 or 0.0.0.0."
for option in INSTALL_WKHTMLTOPDF INSTALL_NGINX ENABLE_SSL GENERATE_RANDOM_PASSWORD; do
    [[ ${!option} == True || ${!option} == False ]] || die "$option must be True or False."
done
if [[ $GENERATE_RANDOM_PASSWORD == False ]]; then
    [[ -n $OE_SUPERADMIN && ! $OE_SUPERADMIN =~ ^[[:space:]] && ! $OE_SUPERADMIN =~ [[:space:]]$ &&
        $OE_SUPERADMIN != *$'\n'* && $OE_SUPERADMIN != *$'\r'* ]] ||
        die "Set a non-empty OE_SUPERADMIN on one line, with no leading or trailing whitespace."
fi
if [[ $INSTALL_NGINX == True ]]; then
    [[ $WEBSITE_NAME =~ ^[[:alnum:]][[:alnum:].-]*$ ]] ||
        die "Set WEBSITE_NAME to the DNS name or IP address for this Nginx site."
    [[ $ODOO_BIND_ADDRESS == 127.0.0.1 ]] ||
        die "Use ODOO_BIND_ADDRESS=127.0.0.1 with Nginx."
    [[ ! -e $nginx_site && ! -L $nginx_site && ! -e $nginx_enabled_site && ! -L $nginx_enabled_site ]] ||
        die "An Nginx site named $OE_CONFIG already exists."
fi
if [[ $ENABLE_SSL == True ]]; then
    [[ $INSTALL_NGINX == True && $WEBSITE_NAME == *.* &&
        $ADMIN_EMAIL =~ ^[^[:space:]@]+@[^[:space:]@]+$ && $ADMIN_EMAIL != odoo@example.com ]] ||
        die "Set INSTALL_NGINX=True, WEBSITE_NAME to a public DNS name and ADMIN_EMAIL for HTTPS."
fi

exec 9>/run/odoo-install.lock
flock -n 9 || die "Another Odoo installation is already running."

if getent passwd "$OE_USER" >/dev/null || getent group "$OE_USER" >/dev/null; then
    die "The system user or group $OE_USER already exists. Choose a fresh OE_USER."
fi
for path in "$OE_HOME" "$config_file" "$service_file" "/etc/init.d/$OE_CONFIG" "/var/log/$OE_USER"; do
    [[ ! -e $path && ! -L $path ]] || die "$path already exists. Choose a fresh OE_USER."
done
[[ -z $(ss -H -ltn "sport = :$OE_PORT") ]] || die "Port $OE_PORT is already in use."
if [[ $ODOO_WORKERS != 0 ]]; then
    [[ $OE_PORT != "$LONGPOLLING_PORT" ]] || die "The HTTP and gevent ports must differ."
    [[ -z $(ss -H -ltn "sport = :$LONGPOLLING_PORT") ]] || die "Port $LONGPOLLING_PORT is already in use."
fi

# Service users must be able to traverse the working directory.
cd /

echo "Installing PostgreSQL 16 and system dependencies from Ubuntu Noble..."
apt-get update
apt-get install -y --no-install-recommends \
    postgresql-16 ca-certificates curl git iproute2 openssl python3 python3-phonenumbers
systemctl start postgresql
pg_version=$(runuser -u postgres -- psql --host=/var/run/postgresql --port=5432 -XAt --no-password -v ON_ERROR_STOP=1 -d postgres -c 'SHOW server_version_num')
[[ $pg_version =~ ^[0-9]+$ ]] && (( pg_version >= 160000 )) ||
    die "The local PostgreSQL cluster on the default socket and port must be version 16 or newer."
existing_role=$(runuser -u postgres -- psql --host=/var/run/postgresql --port=5432 -XAt --no-password -v ON_ERROR_STOP=1 -d postgres \
    -c "SELECT rolname FROM pg_roles WHERE rolname = '$OE_USER'")
[[ -z $existing_role ]] || die "The PostgreSQL role $OE_USER already exists. Choose a fresh OE_USER."

if [[ $INSTALL_WKHTMLTOPDF == True ]]; then
    current_wkhtml=$(wkhtmltopdf --version 2>/dev/null || :)
    if [[ $current_wkhtml != 'wkhtmltopdf 0.12.6'*' (with patched qt)' ]]; then
        echo "Installing wkhtmltopdf with patched Qt ($arch)..."
        # Odoo's official Noble image uses these Jammy builds and upstream checksums.
        wkhtml_temp=$(mktemp -d)
        trap 'rm -rf -- "$wkhtml_temp"' EXIT
        chmod 0755 "$wkhtml_temp"
        wkhtml_package="wkhtmltox_0.12.6.1-3.jammy_${arch}.deb"
        curl -fLSs --retry 3 \
            "https://github.com/wkhtmltopdf/packaging/releases/download/0.12.6.1-3/$wkhtml_package" \
            -o "$wkhtml_temp/$wkhtml_package"
        printf '%s  %s\n' "$wkhtml_sha1" "$wkhtml_temp/$wkhtml_package" | sha1sum -c -
        apt-get install -y --no-install-recommends "$wkhtml_temp/$wkhtml_package"
    fi
    wkhtml_version=$(wkhtmltopdf --version)
    [[ $wkhtml_version == 'wkhtmltopdf 0.12.6'*' (with patched qt)' ]] ||
        die "wkhtmltopdf with patched Qt is required. Found: $wkhtml_version"
fi

echo "Installing Odoo $OE_VERSION Community..."
adduser --system --quiet --home "$OE_HOME" --shell /usr/sbin/nologin --group "$OE_USER"
install -d -m 0750 -o "$OE_USER" -g "$OE_USER" "$OE_HOME" "$OE_HOME/data" "/var/log/$OE_USER"
install -d -m 0755 -o "$OE_USER" -g "$OE_USER" "$OE_HOME/custom/addons"
runuser -u "$OE_USER" -- git clone --depth 1 --single-branch --branch "$OE_VERSION" \
    https://github.com/odoo/odoo.git "$OE_HOME_EXT"

# Use the Debian package list exported by the same Odoo revision we will run.
package_list=$(runuser -u "$OE_USER" -- sh "$OE_HOME_EXT/setup/debinstall.sh" --list)
read -r -a odoo_packages <<< "$package_list"
(( ${#odoo_packages[@]} > 0 )) || die "Odoo returned an empty dependency list."
apt-get install -y --no-install-recommends -- "${odoo_packages[@]}"

runuser -u postgres -- createuser --host=/var/run/postgresql --port=5432 --no-password --createdb --no-createrole --no-superuser "$OE_USER"
runuser -u "$OE_USER" -- psql --host=/var/run/postgresql --port=5432 -XAt --no-password -v ON_ERROR_STOP=1 -d postgres -c 'SELECT current_user'

if [[ $GENERATE_RANDOM_PASSWORD == True ]]; then
    OE_SUPERADMIN=$(openssl rand -hex 24)
fi
install -m 0640 -o "$OE_USER" -g "$OE_USER" /dev/null "$config_file"
cat > "$config_file" <<EOF
[options]
admin_passwd = $OE_SUPERADMIN
db_host = /var/run/postgresql
db_port = 5432
db_user = $OE_USER
data_dir = $OE_HOME/data
addons_path = $OE_HOME_EXT/addons,$OE_HOME/custom/addons
http_interface = $ODOO_BIND_ADDRESS
http_port = $OE_PORT
gevent_port = $LONGPOLLING_PORT
workers = $ODOO_WORKERS
proxy_mode = $INSTALL_NGINX
logfile = /var/log/$OE_USER/$OE_CONFIG.log
EOF

cat > "$service_file" <<EOF
[Unit]
Description=Odoo $OE_VERSION Community ($OE_USER)
After=network.target postgresql.service
Requires=postgresql.service

[Service]
Type=simple
User=$OE_USER
Group=$OE_USER
WorkingDirectory=$OE_HOME_EXT
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/usr/bin/python3 $OE_HOME_EXT/odoo-bin --config=$config_file
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now "$OE_CONFIG.service"
for attempt in {1..60}; do
    if systemctl is-active --quiet "$OE_CONFIG.service" &&
        curl -fsS --max-time 2 "http://127.0.0.1:$OE_PORT/web/health?db_server_status=1" >/dev/null 2>&1; then
        break
    fi
    if [[ $attempt == 60 ]]; then
        systemctl status "$OE_CONFIG.service" --no-pager >&2 || true
        die "Odoo or PostgreSQL did not become ready. See /var/log/$OE_USER/$OE_CONFIG.log."
    fi
    sleep 1
done

if [[ $INSTALL_NGINX == True ]]; then
    apt-get install -y --no-install-recommends nginx
    websocket_port=$OE_PORT
    if [[ $ODOO_WORKERS != 0 ]]; then
        websocket_port=$LONGPOLLING_PORT
    fi
    cat > "$nginx_site" <<EOF
server {
    listen 80;
    server_name $WEBSITE_NAME;

    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-Host \$host;
    proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto \$scheme;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_read_timeout 720s;
    client_max_body_size 0;

    location / {
        proxy_pass http://127.0.0.1:$OE_PORT;
    }

    location /websocket {
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Forwarded-Host \$host;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_pass http://127.0.0.1:$websocket_port;
    }
}
EOF
    ln -s "$nginx_site" "$nginx_enabled_site"
    if ! nginx -t; then
        rm -- "$nginx_enabled_site"
        die "Nginx configuration validation failed. See $nginx_site."
    fi
    systemctl start nginx
    systemctl reload nginx

    if [[ $ENABLE_SSL == True ]]; then
        apt-get install -y --no-install-recommends python3-certbot-nginx
        certbot --nginx --domain "$WEBSITE_NAME" --non-interactive --agree-tos --email "$ADMIN_EMAIL" --redirect
    fi
fi

echo "Odoo $OE_VERSION Community is running on port $OE_PORT."
echo "Service: $OE_CONFIG.service"
echo "Configuration and master database password: $config_file"
echo "Log: /var/log/$OE_USER/$OE_CONFIG.log"
echo "Local URL: http://127.0.0.1:$OE_PORT/web/database/manager"
