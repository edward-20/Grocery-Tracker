# Production deployment

This directory runs the complete single-server production stack:

- TimescaleDB/PostgreSQL, stored in the `grocery-tracker_postgres_data` Docker volume;
- frontend and scraper images published by this repository;
- the one-shot migrator image, invoked by the update service;
- a token-managed Cloudflare Tunnel.

Cloudflare terminates public TLS. Configure the tunnel's public hostname in the
Cloudflare dashboard to point to `http://frontend:3000`; do not publish a host
port for the frontend or database.

## Initial server setup

Install Docker Engine and the Docker Compose plugin. Then copy this repository's
`deploy/` directory to `/opt/grocery-tracker/deploy` and make the update script
executable:

```sh
sudo chmod 0755 /opt/grocery-tracker/deploy/update.sh
sudo install -d -m 0700 /etc/grocery-tracker
sudo install -m 0600 /opt/grocery-tracker/deploy/.env.example /etc/grocery-tracker/.env
sudo install -m 0600 /opt/grocery-tracker/deploy/config.yaml.example /etc/grocery-tracker/config.yaml
sudoedit /etc/grocery-tracker/.env
sudoedit /etc/grocery-tracker/config.yaml
```

Set the same database name, user, and password in both files. `.env` is sourced
by the update script, so use shell-compatible `KEY=value` entries and quote any
value containing spaces or shell metacharacters. Set
`database.host` to `postgres`, because that is the Compose service hostname.
Create a remotely managed Cloudflare Tunnel and place its token in `.env`.

The Docker Hub images are assumed public. For private images, run `docker login`
as root before enabling the timer.

Install and start the timer:

```sh
sudo install -m 0644 /opt/grocery-tracker/deploy/systemd/grocery-tracker-update.service /etc/systemd/system/
sudo install -m 0644 /opt/grocery-tracker/deploy/systemd/grocery-tracker-update.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now grocery-tracker-update.timer
sudo systemctl start grocery-tracker-update.service
```

The initial service run pulls images, starts the database, runs migrations, and
starts the frontend, scraper, and tunnel. The timer runs every 15 minutes.

## Operations

Check update activity with:

```sh
sudo systemctl status grocery-tracker-update.timer
sudo journalctl -u grocery-tracker-update.service -n 100 --no-pager
```

Run an update manually with `sudo systemctl start grocery-tracker-update.service`.
To run the migrator manually, use:

```sh
cd /opt/grocery-tracker/deploy
sudo docker compose --env-file /etc/grocery-tracker/.env run --rm migrator
```

The updater only recreates frontend or scraper when its image ID changes. It
runs the migrator before those recreations when the migrator image changes.
Migrations are intentionally not rolled back automatically; restore the
database from a backup before attempting a manual rollback.

Database backup automation is not included in this directory. Treat the Docker
volume as production data and establish an off-host backup and restore process
before relying on this deployment.
