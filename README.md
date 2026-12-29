# [Odoo](https://www.odoo.com "Odoo's Homepage") Install Script X86 X32 ARM
# Arch detection + wkhtmltopdf via Ubuntu repos (arm64/amd64/i386)

This script is based on the install script from André Schenkels (https://github.com/aschenkels-ictstudio/openerp-install-scripts)
but goes a bit further and has been improved. This script will also give you the ability to define an xmlrpc_port in the .conf file that is generated under /etc/
This script can be safely used in a multi-odoo code base server because the default Odoo port is changed BEFORE the Odoo is started.

## Installing Nginx
If you set the parameter ```INSTALL_NGINX``` to ```True``` you should also configure workers. Without workers you will probably get connection loss issues. Look at [the deployment guide from Odoo](https://www.odoo.com/documentation/20.0/administration/install/deploy.html) on how to configure workers.

## Installation procedure

##### 1. Download the script:
```
sudo wget https://raw.githubusercontent.com/Yenthe666/InstallScript/20.0/odoo_install.sh
```
##### 2. Modify the parameters as you wish.
There are a few things you can configure, this is the most used list:<br/>
```OE_USER``` will be the username for the system user.<br/>
```GENERATE_RANDOM_PASSWORD``` if this is set to ```True``` the script will generate a random password, if set to ```False```we'll set the password that is configured in ```OE_SUPERADMIN```. By default the value is ```True``` and the script will generate a random and secure password.<br/>
```INSTALL_WKHTMLTOPDF``` set to ```False``` if you do not want to install Wkhtmltopdf, if you want to install it you should set it to ```True```.<br/>
```OE_PORT``` is the port where Odoo should run on, for example 8069.<br/>
```OE_VERSION``` is the Odoo version to install, for example ```20.0``` for Odoo V20.<br/>
```IS_ENTERPRISE``` will install the Enterprise version on top of ```20.0``` if you set it to ```True```, set it to ```False``` if you want the community version of Odoo 20.<br/>
```OE_SUPERADMIN``` is the master password for this Odoo installation.<br/>
```INSTALL_NGINX``` is set to ```False``` by default. Set this to ```True``` if you want to install Nginx.<br/>
```WEBSITE_NAME``` Set the website name here for nginx configuration<br/>
```ENABLE_SSL``` Set this to ```True``` to install [certbot](https://github.com/certbot/certbot) and configure nginx with https using a free Let's Encrypted certificate<br/>
```ADMIN_EMAIL``` Email is needed to register for Let's Encrypt registration. Replace the default placeholder with an email of your organisation.<br/>
```INSTALL_NGINX``` and ```ENABLE_SSL``` must be set to ```True``` and the placeholder in ```ADMIN_EMAIL``` must be replaced with a valid email address for certbot installation<br/>
  _By enabling SSL though Let's Encrypt you agree to the following [policies](https://www.eff.org/code/privacy/policy)_ <br/>

#### 3. Make the script executable
```
sudo chmod +x odoo_install.sh
```
##### 4. Execute the script:
```
sudo ./odoo_install.sh
```

## Running Odoo from the terminal

Odoo's Python packages are installed in a virtual environment (`/<instance>/venv`) since the V20 script,
not in Ubuntu's own Python anymore. Running `./odoo-bin` directly therefore fails with an error
like `Could not load the module 'lxml' to patch`.

The command below is a small wrapper around `odoo-bin`. It:

- uses the Python from the instance's virtual environment
- runs as the instance's system user, never as root
- works from any directory
- passes all options on to `odoo-bin`

### Create the command

Set `OE_USER` to the value you used in the install script. The command gets the same name.

```bash
OE_USER="odoo20"

sudo tee "/usr/local/bin/$OE_USER" >/dev/null <<EOF
#!/bin/bash
cd /$OE_USER/$OE_USER-server || exit 1
exec sudo -H -u $OE_USER /$OE_USER/venv/bin/python odoo-bin "\$@"
EOF
sudo chmod 755 "/usr/local/bin/$OE_USER"
```

Repeat this for each instance on the server.

### Use it

The examples use an instance called `odoo20`.

```bash
# Run Odoo with live logs (stop the service first, it uses the same port)
sudo systemctl stop odoo20-server
odoo20 -c /etc/odoo20-server.conf --logfile=
# Press Ctrl+C to stop, then start the service again
sudo systemctl start odoo20-server

# Update a module (restart the service afterwards to load the new code)
odoo20 -c /etc/odoo20-server.conf -d YOUR_DB -u YOUR_MODULE --stop-after-init --no-http
sudo systemctl restart odoo20-server

# Open an Odoo shell
odoo20 shell -c /etc/odoo20-server.conf -d YOUR_DB --no-http
```

Good to know:

- Use full paths for files, because the command runs from the Odoo source folder.
- You need sudo rights to use it.
- Use it for development and maintenance. In production, run Odoo through the systemd service.

## Where should I host Odoo?
There are plenty of great services that offer good hosting. The script has been tested with a few major players such as [Google Cloud](https://cloud.google.com/), [Hetzner](https://www.hetzner.com/), [Amazon AWS](https://aws.amazon.com/) and [DigitalOcean](https://www.digitalocean.com/products/droplets/).
If you'd like you can use my [DigitalOcean referral link](https://m.do.co/c/d605cc420682) which gives you a 200$ voucher for free for the first 60 days.

## Minimal server requirements
While technically you can run an Odoo instance on 1GB (1024MB) of RAM it is absolutely not advised. A Linux instance typically uses 300MB-500MB and the rest has to be split among Odoo, postgreSQL and others. If you install an Odoo you should make sure to use at least 2GB of RAM. This script might fail with less resources too.
There are known issues on DigitalOcean for example where the installation crashes on 1GB RAM machines. See https://github.com/Yenthe666/InstallScript/issues/243

