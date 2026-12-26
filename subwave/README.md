# SUB/WAVE Native Radio Station Installer

A native (non-Docker) installation script for deploying **SUB/WAVE** on Ubuntu 24.04, together with the supporting radio and music services:

- **SUB/WAVE** – radio station web interface, controller and music router
- **Icecast-KH** – audio streaming server
- **Liquidsoap** – broadcast automation and audio processing
- **Navidrome** – music library and web-based music player
- **Nginx** – reverse proxy for the SUB/WAVE web interface and audio streams
- **Piper** – text-to-speech voice engine
- **Kokoro ONNX** – optional additional voice engine
- **Audio analysis tools** – BPM, musical key and loudness analysis

The installer builds and configures the services as native Linux services managed by `systemd`. It does not use Docker.

> **Important:** This installer targets Ubuntu 24.04 LTS on `amd64` or `arm64`. It changes system packages, creates system users and service units, configures Nginx, and enables UFW. Review the script and its effects before running it on an existing server.

---

## Contents

- [Features](#features)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Before installation](#before-installation)
- [Installation](#installation)
- [Installer options](#installer-options)
- [First-time setup](#first-time-setup)
- [Music library](#music-library)
- [Services and ports](#services-and-ports)
- [Configuration and data locations](#configuration-and-data-locations)
- [Service management](#service-management)
- [Logs and troubleshooting](#logs-and-troubleshooting)
- [Updating and rerunning](#updating-and-rerunning)
- [Security and production deployment](#security-and-production-deployment)
- [Backup and recovery](#backup-and-recovery)
- [Uninstallation](#uninstallation)
- [Credits and upstream projects](#credits-and-upstream-projects)

---

## Features

### Radio station platform

- Installs the selected SUB/WAVE release (default: `v1.35.0`).
- Builds the SUB/WAVE web player, controller and router.
- Creates separate `systemd` services for the web player, controller, router and broadcast stack.
- Configures Nginx as the public-facing reverse proxy.
- Provides the SUB/WAVE onboarding page and listening page.

### Streaming and broadcast

- Builds a private Icecast-KH installation under `/opt/subwave`.
- Uses Liquidsoap for radio automation and broadcast processing.
- Keeps the Icecast status and administration endpoints on loopback in the generated configuration.
- Configures the audio stream proxy through Nginx.
- Installs the Icecast status JSON/XSL files required by the application.

### Music library

- Installs Navidrome.
- Uses `/srv/music` as the music library directory.
- Configures Navidrome to scan the library every 15 minutes.
- Creates or validates the Navidrome administrator account using generated credentials.

### Voice and audio analysis

- Installs Piper and its configured English voice.
- Attempts to install Kokoro ONNX as an optional voice engine. If that installation fails, the installer continues with Piper.
- Installs Python audio-analysis dependencies for BPM, musical key and loudness analysis.

---

## Architecture

```text
                         Listeners / Station Admin
                                    |
                                    v
                              Nginx (public)
                                    |
                 +------------------+------------------+
                 |                  |                  |
                 v                  v                  v
          SUB/WAVE Web        SUB/WAVE API        Audio streams
             :7700               :7701               :7702
                 |                  |                  |
                 +------------------+------------------+
                                    |
                                    v
                              SUB/WAVE Router
                                  :4534
                                    |
                                    v
                             Music / Station
                               state and data

          Navidrome :4533  --->  /srv/music
          Liquidsoap  --->  Icecast-KH  --->  listeners
          Piper / Kokoro ---> voice generation
          Audio analyzer ---> BPM / key / loudness
```

The default Nginx public port for SUB/WAVE is `8090`. Navidrome uses `4533` by default. Internal application services use loopback-oriented service configuration; do not expose their internal ports directly to the Internet.

---

## Requirements

### Supported platform

| Requirement | Supported value |
|---|---|
| Operating system | Ubuntu 24.04 LTS |
| CPU architecture | `amd64` or `arm64` |
| Privileges | Root or `sudo` |
| Network | Internet access to download packages, source code and models |
| Build memory | Allow approximately 4 GB RAM plus swap for the SUB/WAVE build |

The installer checks the operating system and CPU architecture. Other Ubuntu releases and architectures are not supported by the script as written.

### Recommended server sizing

These are planning suggestions, not measured minimums. Actual requirements depend on concurrent listeners, audio formats, voice generation and analysis workload.

| Resource | Suggested starting point |
|---|---|
| CPU | 4 vCPU or more |
| RAM | 8 GB or more |
| Storage | SSD; size according to the music library |
| Network | Stable uplink with sufficient upload bandwidth |
| Swap | Configure enough swap to support the build if RAM is limited |

For a production radio station with many listeners, size network bandwidth and CPU based on the number of concurrent streams and selected audio bitrate.

### Prepare the server

1. Provision a clean Ubuntu 24.04 server.
2. Connect using an account with `sudo` access.
3. Confirm that the server has working DNS and Internet connectivity.
4. Check that the chosen public ports are not already occupied.
5. Make sure you know the SSH port before running the installer.

Useful checks:

```bash
lsb_release -a
uname -m
free -h
df -h
ip -br address
ss -lntup
```

---

## Before installation

### Review the script

Read the installer before executing it:

```bash
less install-subwave.sh
```

The script performs privileged system changes. In particular, it:

- Installs packages through APT.
- Adds the official Liquidsoap package repository using its setup script.
- Downloads upstream source code, application releases and voice models.
- Builds Icecast-KH and the SUB/WAVE application components.
- Creates the `subwave` system user and application directories.
- Writes Nginx and `systemd` configuration.
- Enables and configures UFW.

### Check for port conflicts

The installer uses these default public ports:

- `8090` – SUB/WAVE web interface
- `4533` – Navidrome

It also checks several internal ports used by the application. Review current listeners before installation:

```bash
sudo ss -lntup
```

If Nginx is already installed, the installer does not remove its default site automatically. Review your existing Nginx configuration before proceeding.

---

## Installation

### 1. Download or clone the repository

If you publish this script in a GitHub repository, clone that repository:

```bash
git clone https://github.com/YOUR_GITHUB_USERNAME/YOUR_REPOSITORY.git
cd YOUR_REPOSITORY
```

If the script is stored in a subdirectory, change into that directory.

### 2. Make the script executable

```bash
chmod +x install-subwave.sh
```

### 3. Run the installer

```bash
sudo ./install-subwave.sh
```

Alternatively:

```bash
sudo bash install-subwave.sh
```

If ports are not supplied as command-line options, the installer asks for them interactively when run from a terminal. The defaults are:

- SUB/WAVE: `8090`
- Navidrome: `4533`

Press Enter to accept a default.

### 4. Wait for the installation checks

The installer downloads and builds the required components, configures the services, starts them and checks the local HTTP endpoints.

A successful installation prints the access URLs, music directory, credentials location, settings file and log locations.

Do not close the session while the installation is running.

---

## Installer options

The script supports these command-line options:

| Option | Purpose | Default |
|---|---|---|
| `--version` | SUB/WAVE release tag | `v1.35.0` |
| `--port` | Public Nginx port for SUB/WAVE | `8090` |
| `--navidrome-port` | Navidrome web port | `4533` |
| `--navidrome-version` | Exact Navidrome version | Latest release detected by the script |
| `-h`, `--help` | Display usage information | — |

### Examples

Use the default versions and ports:

```bash
sudo bash install-subwave.sh
```

Choose a different SUB/WAVE version:

```bash
sudo bash install-subwave.sh --version v1.35.0
```

Choose custom web ports:

```bash
sudo bash install-subwave.sh --port 8090 --navidrome-port 4533
```

Pin the SUB/WAVE and Navidrome versions:

```bash
sudo bash install-subwave.sh \
  --version v1.35.0 \
  --navidrome-version 0.x.y \
  --port 8090 \
  --navidrome-port 4533
```

Replace `0.x.y` with a real Navidrome release version.

Display help:

```bash
bash install-subwave.sh --help
```

The installer saves the selected ports and Navidrome version in `/etc/subwave/install.conf` for later runs.

---

## First-time setup

After successful installation, the script prints the server IP and URLs.

| Service | Default URL |
|---|---|
| SUB/WAVE onboarding | `http://SERVER_IP:8090/onboarding` |
| SUB/WAVE player | `http://SERVER_IP:8090/listen` |
| Navidrome | `http://SERVER_IP:4533` |

Replace `SERVER_IP` with your server's IP address. If you selected custom ports, use those ports instead.

### Retrieve generated credentials

The installer creates credentials locally:

```bash
sudo cat /etc/subwave/credentials
```

Protect this file. It contains administrator credentials and must not be committed to GitHub or shared publicly.

Change default or generated passwords through the relevant application interfaces after initial setup, where supported.

### Configure the public URL

The environment file contains a `SITE_URL` setting. For a domain-based deployment, edit it to match the public URL you intend to use:

```bash
sudo nano /etc/subwave/subwave.env
```

For example:

```ini
SITE_URL=https://radio.example.com
```

Restart the relevant services after changing environment settings.

---

## Music library

The default music directory is:

```text
/srv/music
```

Copy audio files into this directory. For example:

```bash
sudo mkdir -p /srv/music
sudo cp /path/to/music/*.mp3 /srv/music/
```

The installer sets the directory permissions for the music service. Navidrome is configured to scan the music directory every 15 minutes.

Check the Navidrome service if new music does not appear:

```bash
sudo systemctl status navidrome
sudo journalctl -u navidrome -n 100 --no-pager
```

---

## Services and ports

### systemd services

The installer creates these SUB/WAVE services:

| Service | Role |
|---|---|
| `subwave-web` | SUB/WAVE web player |
| `subwave-controller` | SUB/WAVE controller |
| `subwave-broadcast` | Icecast-KH and Liquidsoap broadcast process |
| `subwave-router` | Music router |
| `navidrome` | Music library and player |
| `nginx` | Public reverse proxy |

### Port reference

| Port | Component | Intended use |
|---:|---|---|
| `8090/tcp` | Nginx | SUB/WAVE web interface; configurable |
| `4533/tcp` | Navidrome | Music library web interface; configurable |
| `7700/tcp` | SUB/WAVE web | Internal web application |
| `7701/tcp` | SUB/WAVE controller | Internal controller/API |
| `7702/tcp` | Icecast-KH | Internal streaming/status endpoint |
| `4534/tcp` | SUB/WAVE router | Internal music router |
| `1234/tcp` | Reserved/check | Checked by installer; not intended as a public service |

The installer configures UFW to allow the detected SSH port, ports `80` and `443`, and the selected SUB/WAVE and Navidrome ports. It then enables UFW.

**Important:** The default configuration does not automatically provide HTTPS certificates. Allowing ports `80` and `443` in UFW does not mean TLS has been configured.

---

## Configuration and data locations

| Path | Purpose |
|---|---|
| `/opt/subwave/app` | SUB/WAVE application |
| `/opt/subwave/node` | Private Node.js runtime |
| `/opt/subwave/icecast` | Private Icecast-KH installation |
| `/opt/subwave/piper` | Piper voice engine |
| `/opt/subwave/piper-voices` | Piper voice model files |
| `/opt/subwave/kokoro` | Optional Kokoro runtime and models |
| `/opt/subwave/analyzer` | Python audio-analysis environment |
| `/opt/subwave/etc` | Generated broadcast configuration |
| `/var/sub-wave` | SUB/WAVE station state and router data |
| `/var/lib/subwave` | SUB/WAVE service home and Icecast data |
| `/var/log/subwave` | SUB/WAVE application logs |
| `/srv/music` | Music library |
| `/etc/subwave/subwave.env` | Application environment settings |
| `/etc/subwave/credentials` | Generated administrator credentials |
| `/etc/subwave/install.conf` | Saved installer settings |
| `/etc/navidrome/navidrome.toml` | Navidrome configuration |
| `/etc/nginx/sites-available/subwave` | Nginx site configuration |
| `/etc/systemd/system/` | SUB/WAVE systemd unit files |

Back up station state, music, configuration and credentials securely.

---

## Service management

### Check all SUB/WAVE services

```bash
sudo systemctl status subwave-web
sudo systemctl status subwave-controller
sudo systemctl status subwave-broadcast
sudo systemctl status subwave-router
sudo systemctl status navidrome
sudo systemctl status nginx
```

### Restart SUB/WAVE

```bash
sudo systemctl restart subwave-web
sudo systemctl restart subwave-controller
sudo systemctl restart subwave-broadcast
sudo systemctl restart subwave-router
```

### Restart all SUB/WAVE services

```bash
for service in subwave-web subwave-controller subwave-broadcast subwave-router; do
  sudo systemctl restart "$service"
done
```

### Enable services at boot

The installer enables the services automatically. To check:

```bash
systemctl is-enabled subwave-web
systemctl is-enabled subwave-controller
systemctl is-enabled subwave-broadcast
systemctl is-enabled subwave-router
systemctl is-enabled navidrome
systemctl is-enabled nginx
```

---

## Logs and troubleshooting

### Follow service logs

```bash
sudo journalctl -u subwave-web -f
sudo journalctl -u subwave-controller -f
sudo journalctl -u subwave-broadcast -f
sudo journalctl -u subwave-router -f
sudo journalctl -u navidrome -f
sudo journalctl -u nginx -f
```

### Review application log files

```bash
sudo ls -lah /var/log/subwave/
```

### Check listening ports

```bash
sudo ss -lntup
```

### Check Nginx configuration

```bash
sudo nginx -t
sudo systemctl status nginx
```

### Check UFW

```bash
sudo ufw status verbose
```

### Check the SUB/WAVE HTTP endpoints locally

Use the port selected during installation:

```bash
curl -I http://127.0.0.1:8090/onboarding
curl -I http://127.0.0.1:8090/listen
curl -fsS http://127.0.0.1:8090/api/health
```

Check the internal service endpoints:

```bash
curl -fsS http://127.0.0.1:7701/health
curl -fsS http://127.0.0.1:7702/status-json.xsl
curl -fsS http://127.0.0.1:4533/ping
```

If you chose different ports, substitute the correct values.

### Common issues

**Port already in use**

```bash
sudo ss -lntup
```

Choose another public port with `--port` or `--navidrome-port`. Internal port conflicts must be resolved before installation.

**SUB/WAVE build fails**

The build needs sufficient memory and disk space. Check:

```bash
free -h
df -h
```

Review the terminal output and the relevant service/build logs.

**Navidrome is unavailable**

```bash
sudo systemctl status navidrome
sudo journalctl -u navidrome -n 100 --no-pager
```

**Broadcast service is not running**

```bash
sudo systemctl status subwave-broadcast
sudo journalctl -u subwave-broadcast -n 150 --no-pager
```

**Nginx configuration fails**

```bash
sudo nginx -t
```

Inspect `/etc/nginx/sites-available/subwave` and check whether another Nginx site or service is using the same port.

---

## Updating and rerunning

The script is designed to be rerun while retaining important station data, music and credentials. It saves installation settings and avoids recreating the credentials file when it already exists.

However, rerunning is not a substitute for a tested upgrade procedure. The script downloads the requested SUB/WAVE release and rebuilds application components. Back up your station state and configuration before rerunning it.

Example:

```bash
sudo bash install-subwave.sh --version v1.35.0
```

Do not assume that every future upstream release will be compatible with this installer. It deliberately checks for expected upstream file content and stops if some expected content has changed.

---

## Security and production deployment

This installer is a starting point for deploying the services. Complete the following tasks before exposing a production station to the public Internet.

### HTTPS and domain

- Point your radio domain to the server.
- Configure a trusted TLS certificate.
- Configure Nginx HTTPS and HTTP-to-HTTPS redirection as appropriate.
- Set `SITE_URL` to the correct public URL.
- Test both the web interface and audio streaming through HTTPS.

The script explicitly does **not** configure SSL certificates.

### Firewall and network exposure

- Verify the SSH port is allowed before enabling UFW.
- Review all UFW rules after installation.
- Keep internal service ports inaccessible from the public Internet.
- Expose only the ports required for the intended public services.
- Restrict administrative interfaces where practical.

The installer enables UFW and allows the detected SSH port, `80`, `443`, and the configured SUB/WAVE and Navidrome ports. Review this behavior against your existing firewall policy before running it on a server that already hosts other services.

### Credentials and access

- Keep `/etc/subwave/credentials` private.
- Do not upload credentials, `.env` files, private keys or passwords to GitHub.
- Use strong unique passwords.
- Limit administrator access.
- Keep Ubuntu and all installed components updated.

### Backups and monitoring

- Back up music, station state and configuration.
- Monitor disk space, CPU, memory, network throughput and listener counts.
- Test recovery before relying on the station for important broadcasts.

---

## Backup and recovery

At minimum, include these paths in your backup plan:

```text
/srv/music
/var/sub-wave
/var/lib/subwave
/etc/subwave
/etc/navidrome
/etc/nginx/sites-available/subwave
/etc/systemd/system/subwave-*.service
```

Protect backups containing credentials. The application binaries and downloaded models can generally be reinstalled, but station state, configuration and music may be difficult or impossible to reconstruct.

A simple example of creating a compressed backup archive:

```bash
sudo tar -czf subwave-backup-$(date +%F).tar.gz \
  /srv/music \
  /var/sub-wave \
  /var/lib/subwave \
  /etc/subwave \
  /etc/navidrome \
  /etc/nginx/sites-available/subwave
```

Store the archive securely off the server. For large music libraries, use a backup method suited to the library size rather than relying on a single local archive.

---

## Uninstallation

The installer does not provide an automated uninstall command.

Removing the application requires a planned manual process. Before removing anything:

1. Back up music, station state, configuration and credentials.
2. Identify whether Nginx, Node.js, Liquidsoap or other packages are shared with other applications.
3. Disable and remove only the SUB/WAVE-specific service units and Nginx site.
4. Review the dedicated `/opt/subwave` and `/var` directories before deleting them.
5. Review UFW rules and remove only rules added for this installation.
6. Keep Navidrome data or music if they are still needed.

Do not blindly remove shared system packages or reset UFW on a multi-purpose server.

---

## Credits and upstream projects

This installer downloads and integrates upstream projects. Refer to their official repositories and documentation for project details, support and licensing:

- [SUB/WAVE](https://github.com/perminder-klair/subwave)
- [Navidrome](https://github.com/navidrome/navidrome)
- [Icecast-KH](https://github.com/karlheyes/icecast-kh)
- [Icecast Server](https://github.com/xiph/Icecast-Server)
- [Liquidsoap](https://www.liquidsoap.info/)
- [Piper](https://github.com/rhasspy/piper)
- [Kokoro ONNX](https://github.com/thewh1teagle/kokoro-onnx)
- [Node.js](https://nodejs.org/)

Each upstream project retains its own licence and trademarks. Check the relevant licences and redistribution terms before distributing a bundled package or making licensing claims about this installer.

---

## Contributing

Contributions are welcome. When submitting changes:

1. Describe the Ubuntu version and architecture tested.
2. Include the exact installer options used.
3. Provide relevant error output with secrets removed.
4. Explain any changes to ports, paths, service names or firewall behavior.
5. Test on a clean Ubuntu 24.04 system where possible.

Never include passwords, private keys, access tokens, personal music files or server-specific secrets in issues or pull requests.

---

## Disclaimer

This project automates installation and configuration of third-party software. It is provided as-is, without a guarantee that every environment, upstream release or server configuration will work without modification.

Review the script before execution, maintain backups and secure the server before using it for a public-facing radio station.
