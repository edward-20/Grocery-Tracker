# Deployment

This directory runs the complete single-server production stack:

- TimescaleDB/PostgreSQL, stored in the `grocery-tracker_postgres_data` Docker volume;
- frontend and scraper images published by this repository;
- the one-shot migrator image, invoked by the update service;
- a token-managed Cloudflare Tunnel.

Cloudflare terminates public TLS. Configure the tunnel's public hostname in the
Cloudflare dashboard to point to `http://frontend:3000`; do not publish a host
port for the frontend or database.

## Common configuration

Copy `.env.example` and `config.yaml.example` to the platform-specific private
configuration location below. Set the same database name, user, and password in
both files. `.env` is sourced by the update script, so use shell-compatible
`KEY=value` entries and quote any value containing spaces or shell
metacharacters. Set `database.host` to `postgres`, because that is the Compose
service hostname.

Create a remotely managed Cloudflare Tunnel and place its token in `.env`.
Configure the tunnel's public hostname in the Cloudflare dashboard to target
`http://frontend:3000`.

The Docker Hub images are assumed public. For private images, authenticate the
account that runs the updater with `docker login`.

## Linux (systemd)

Install Docker Engine and the Docker Compose plugin. Copy `deploy/` to
`/opt/grocery-tracker/deploy`, then create the host-only configuration:

```sh
sudo chmod 0755 /opt/grocery-tracker/deploy/update.sh
sudo install -d -m 0700 /etc/grocery-tracker
sudo install -m 0600 /opt/grocery-tracker/deploy/.env.example /etc/grocery-tracker/.env
sudo install -m 0600 /opt/grocery-tracker/deploy/config.yaml.example /etc/grocery-tracker/config.yaml
sudoedit /etc/grocery-tracker/.env
sudoedit /etc/grocery-tracker/config.yaml
```

Install and start the root-owned systemd timer:

```sh
sudo install -m 0644 /opt/grocery-tracker/deploy/systemd/grocery-tracker-update.service /etc/systemd/system/
sudo install -m 0644 /opt/grocery-tracker/deploy/systemd/grocery-tracker-update.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now grocery-tracker-update.timer
sudo systemctl start grocery-tracker-update.service
```

## macOS (Docker Desktop and launchd)

This option is intended for a Mac that remains signed in to the deployment
account. Install and start Docker Desktop, ensure `docker compose version`
works in that account's terminal, and copy `deploy/` to
`$HOME/grocery-tracker/deploy`.

```sh
chmod 0755 "$HOME/grocery-tracker/deploy/update.sh"
mkdir -p "$HOME/.config/grocery-tracker" "$HOME/.cache"
chmod 700 "$HOME/.config/grocery-tracker"
install -m 600 "$HOME/grocery-tracker/deploy/.env.example" "$HOME/.config/grocery-tracker/.env"
install -m 600 "$HOME/grocery-tracker/deploy/config.yaml.example" "$HOME/.config/grocery-tracker/config.yaml"
${EDITOR:-vi} "$HOME/.config/grocery-tracker/.env"
${EDITOR:-vi} "$HOME/.config/grocery-tracker/config.yaml"
```

Create the LaunchAgent from the template, replacing the literal `__HOME__`
placeholders with the deployment account's absolute home directory:

```sh
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
sed "s|__HOME__|$HOME|g" "$HOME/grocery-tracker/deploy/launchd/com.grocery-tracker.update.plist.template" \
  > "$HOME/Library/LaunchAgents/com.grocery-tracker.update.plist"
plutil -lint "$HOME/Library/LaunchAgents/com.grocery-tracker.update.plist"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.grocery-tracker.update.plist"
```

The LaunchAgent runs once when loaded and then every 15 minutes while that user
session and Docker Desktop are running. Run an initial update manually after
Docker Desktop is ready:

```sh
DEPLOYMENT_DIR="$HOME/grocery-tracker/deploy" \
ENVIRONMENT_FILE="$HOME/.config/grocery-tracker/.env" \
UPDATE_LOCK_DIRECTORY="$HOME/.cache/grocery-tracker-update.lock" \
"$HOME/grocery-tracker/deploy/update.sh"
```

To unload the agent, use:

```sh
launchctl bootout "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.grocery-tracker.update.plist"
```

## Operations

The initial updater run pulls images, starts the database, runs migrations, and
starts the frontend, scraper, and tunnel. Every later check recreates frontend
or scraper only when its image ID changes, and runs migrations first when the
migrator image changes.

Linux logs and manual updates:

Check update activity with:

```sh
sudo systemctl status grocery-tracker-update.timer
sudo journalctl -u grocery-tracker-update.service -n 100 --no-pager
```

macOS logs and manual updates:

```sh
tail -f "$HOME/Library/Logs/grocery-tracker-update.log"
tail -f "$HOME/Library/Logs/grocery-tracker-update.error.log"
launchctl kickstart -k "gui/$(id -u)/com.grocery-tracker.update"
```

To run the migrator manually on Linux:

```sh
cd /opt/grocery-tracker/deploy
sudo docker compose --env-file /etc/grocery-tracker/.env run --rm migrator
```

On macOS:

```sh
cd "$HOME/grocery-tracker/deploy"
docker compose --env-file "$HOME/.config/grocery-tracker/.env" run --rm migrator
```

Migrations are intentionally not rolled back automatically; restore the
database from a backup before attempting a manual rollback.

Database backup automation is not included in this directory. Treat the Docker
volume as production data and establish an off-host backup and restore process
before relying on this deployment.
