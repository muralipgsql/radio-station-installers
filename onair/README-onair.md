# ONAIR – Rivendell / Rivolution Radio Station Installer

Automated native installation for a desktop-based radio broadcast workstation on **Ubuntu 24.04**.

This installer configures a broadcast chain built around:

- **Rivolution** – a Rivendell-based radio automation and playout system
- **PipeWire / JACK compatibility** – shared audio graph for Rivendell and encoder tools
- **GlassCoder** – audio encoder and Icecast source client
- **GlassGui** – graphical stream encoder interface
- **Icecast2** – streaming server
- **FFmpeg** – used for a short Icecast source self-test
- **Wirecast** – external streaming destination/client in the documented workflow

The target broadcast chain is:

```text
Rivolution / Rivendell playout
            |
            v
     PipeWire / JACK
            |
            v
       GlassCoder
            |
            v
         Icecast
            |
            v
        Wirecast
```

The installer configures the system audio environment, creates the `rd` account, connects Rivendell playout outputs to GlassCoder inputs, configures Icecast credentials, and prepares GlassGui for desktop users.

> **Important:** This is a workstation-oriented installer for Ubuntu 24.04, not a generic headless VPS installer. It changes networking configuration in certain cases, installs Rivolution and audio packages, modifies PipeWire/JACK and systemd configuration, configures Icecast, and may enable a headless encoder service. Review the script before running it.

---

## Contents

- [Features](#features)
- [Broadcast architecture](#broadcast-architecture)
- [Requirements](#requirements)
- [Before installation](#before-installation)
- [Installation](#installation)
- [Configuration options](#configuration-options)
- [After installation](#after-installation)
- [Streaming with GlassGui](#streaming-with-glassgui)
- [Optional headless GlassCoder service](#optional-headless-glasscoder-service)
- [Services, ports and paths](#services-ports-and-paths)
- [Diagnostics and troubleshooting](#diagnostics-and-troubleshooting)
- [Security considerations](#security-considerations)
- [Updating and rerunning](#updating-and-rerunning)
- [Backup and recovery](#backup-and-recovery)
- [Uninstallation and important warnings](#uninstallation-and-important-warnings)
- [Upstream projects](#upstream-projects)

---

## Features

### Rivolution / Rivendell

- Installs Rivolution using the upstream unified installer.
- Configures the standalone Debian package installation path.
- Creates or uses the `rd` system account.
- Configures the Rivendell audio card for JACK.
- Protects the `pipewire-jack` package from accidental removal by marking it as held.
- Adds existing desktop login users to the `audio` group.

### Shared PipeWire / JACK audio graph

- Uses the system-wide PipeWire runtime at `/run/pipewire-system`.
- Configures permissions so desktop users can access the shared audio sockets.
- Provides a wrapper so GlassGui, GlassCoder and QjackCtl use the Rivendell audio graph.
- Adds systemd ordering so Rivendell starts after the PipeWire and WirePlumber system services.
- Creates an automatic linker that connects Rivendell playout outputs to GlassCoder stereo inputs.
- Stores the corresponding connections in Rivolution's `patchbay.json`.

### GlassCoder and GlassGui

- Installs `glasscoder` and `glassgui`.
- Checks which audio codec is available and prefers MP3 when listed.
- Configures GlassGui with the Icecast source details.
- Creates desktop launchers for GlassGui and QjackCtl.
- Sets the default stream format to stereo, 48 kHz and 128 kbps.

### Icecast2

- Installs and enables Icecast2.
- Generates source, admin and relay passwords.
- Configures the source and admin credentials in Icecast.
- Raises the configured source connection limit to 20.
- Performs a short local test stream using FFmpeg.
- Saves the generated credentials in a root-only file.

### Optional headless encoding

- Can enable a `glasscoder-onair` systemd service.
- Runs GlassCoder as `rd`, using the shared PipeWire/JACK graph.
- Keeps the GUI and headless encoder from using the same mount point by assigning a separate GUI mount when headless mode is enabled.

---

## Broadcast architecture

```text
+-----------------------------------+
| Rivolution / Rivendell            |
| RDAirPlay / playout                |
| Runs as: rd                       |
+----------------+------------------+
                 |
                 | JACK audio ports
                 v
+-----------------------------------+
| PipeWire + WirePlumber            |
| System audio graph                |
| /run/pipewire-system              |
+----------------+------------------+
                 |
                 | Automatic port links
                 v
+-----------------------------------+
| GlassCoder / GlassGui             |
| MP3 preferred, 128 kbps, stereo   |
+----------------+------------------+
                 |
                 | Icecast source connection
                 v
+-----------------------------------+
| Icecast2                          |
| HTTP streaming server :8000       |
+----------------+------------------+
                 |
                 | Stream URL
                 v
+-----------------------------------+
| Wirecast / listeners              |
+-----------------------------------+
```

### Process ownership

The installer is designed around this ownership model:

| Component | Account / context |
|---|---|
| PipeWire system audio graph | `rd` |
| WirePlumber system audio graph | `rd` |
| Rivendell services | `rd` |
| Rivolution API | `rd` |
| Automatic audio linker | `rd` |
| Optional headless GlassCoder | `rd` |
| Icecast2 | Package-managed Icecast account |
| Desktop GlassGui | Logged-in desktop user, connected to `rd` audio graph |

The installer deliberately does not remove PipeWire or PipeWire-JACK. Rivolution depends on these components.

---

## Requirements

### Supported operating system

| Requirement | Supported value |
|---|---|
| Operating system | Ubuntu 24.04 |
| Machine type | Desktop/workstation or VM with a working audio environment |
| Privileges | Root via `sudo` |
| Network | Working default route and Internet access |
| Audio | PipeWire and PipeWire-JACK |
| Desktop | Recommended for the GlassGui workflow |

The script checks that the OS is Ubuntu 24.x and requires connectivity to GitHub.

### Suggested resources

These are general planning recommendations, not hard minimums established by the installer:

| Resource | Suggested starting point |
|---|---|
| CPU | 4 vCPU or more |
| RAM | 8 GB or more |
| Storage | SSD, with additional capacity for audio files and recordings |
| Network | Stable connection with adequate upload bandwidth |
| Audio | Working audio device or configured virtual audio graph |

A VM may need suitable audio-device or virtual-audio configuration depending on how the workstation is operated.

### Prepare the machine

Before running the installer:

1. Install a fresh Ubuntu 24.04 system.
2. Confirm that the machine has a working network interface and default route.
3. Confirm that GitHub is reachable.
4. Decide the password for the `rd` account.
5. Check whether Icecast port `8000` is already in use.
6. Review existing Netplan, firewall and audio configuration.

Useful checks:

```bash
lsb_release -a
ip -br address
ip route
ping -c 2 github.com
free -h
df -h
sudo ss -lntup
```

---

## Before installation

### Review what the script changes

The installer performs privileged operations. Among other things, it:

- Installs APT packages and Rivolution.
- May modify a Netplan file if it detects a default gateway that looks like a netmask.
- May add a default route if one is missing.
- Creates the `rd` account password if required.
- Adds desktop users to the `audio` group.
- Changes audio resource limits.
- Installs GlassCoder, GlassGui and Icecast2.
- Writes PipeWire, Rivendell and systemd configuration.
- Creates helper scripts in `/usr/local/bin`.
- Writes GlassGui configuration for existing users and future users.
- Creates an Icecast credentials file under `/root`.
- Enables the automatic audio linker service.

Do not run it blindly on a machine with a custom network or audio setup. Back up important configuration first.

### Check the network

The script attempts to identify the default network interface, IPv4 address and gateway. If a Netplan route contains a suspicious gateway value matching a `255.x.x.x` pattern, the script backs up that YAML file to `/root` and attempts to replace the value.

If no default route exists, it attempts to add one. Confirm that the detected gateway is correct for your network before running the installer.

---

## Installation

### 1. Obtain the script

Clone your GitHub repository or download the installer file. For example:

```bash
git clone https://github.com/YOUR_GITHUB_USERNAME/YOUR_REPOSITORY.git
cd YOUR_REPOSITORY
```

If the script is stored in a subdirectory, change to that directory.

### 2. Review the installer

```bash
less install-onair-ubuntu24.sh
```

### 3. Make it executable

```bash
chmod +x install-onair-ubuntu24.sh
```

### 4. Run it

```bash
sudo ./install-onair-ubuntu24.sh
```

The installer prompts for the password of the `rd` user if `RD_PASSWORD` is not supplied.

### 5. Wait for completion

The script logs its output to:

```text
/var/log/onair-install.log
```

At the end, it prints the generated credential file location, stream URL, suggested GlassGui steps and the recommendation to reboot.

### 6. Reboot

A reboot is recommended after installation:

```bash
sudo reboot
```

This helps ensure the PipeWire, WirePlumber, Rivendell and audio-linker startup order is applied cleanly.

---

## Configuration options

The installer supports these environment variables:

| Variable | Purpose | Default |
|---|---|---|
| `RD_PASSWORD` | Password for the `rd` account | Prompted interactively |
| `HOSTNAME_RD` | Rivolution hostname | `onair` |
| `GATEWAY` | Network gateway override | Auto-detected |
| `ICECAST_MOUNT` | Icecast mount point | `/air` |
| `ONAIR_HEADLESS_ENCODER` | Enable the always-on GlassCoder service when set to `yes` | `no` |
| `ICECAST_SOURCE_PASSWORD` | Icecast source password | Randomly generated |
| `ICECAST_ADMIN_PASSWORD` | Icecast admin password | Randomly generated |

The relay password is generated by the script.

### Examples

Run with the default configuration and enter the `rd` password interactively:

```bash
sudo ./install-onair-ubuntu24.sh
```

Set the Rivolution hostname:

```bash
sudo HOSTNAME_RD=studio1 ./install-onair-ubuntu24.sh
```

Set the Icecast mount point:

```bash
sudo ICECAST_MOUNT=/live ./install-onair-ubuntu24.sh
```

Provide the `rd` password through the environment:

```bash
sudo RD_PASSWORD='REPLACE_WITH_A_STRONG_PASSWORD' \
  ./install-onair-ubuntu24.sh
```

Enable the optional headless encoder:

```bash
sudo ONAIR_HEADLESS_ENCODER=yes \
  ./install-onair-ubuntu24.sh
```

Combine options:

```bash
sudo RD_PASSWORD='REPLACE_WITH_A_STRONG_PASSWORD' \
  HOSTNAME_RD=studio1 \
  ICECAST_MOUNT=/air \
  ONAIR_HEADLESS_ENCODER=no \
  ./install-onair-ubuntu24.sh
```

Avoid placing real passwords in shell history or shared command logs. Prefer the interactive prompt for the `rd` password. If you use environment variables for credentials, take care that they are not exposed to other users or process-inspection tools.

---

## After installation

### Credential file

Generated credentials are stored in:

```text
/root/onair-credentials.txt
```

Read them as root:

```bash
sudo cat /root/onair-credentials.txt
```

The file includes:

- `rd` account password
- Icecast source username and password
- Icecast admin username and password
- Icecast status page URL
- Stream URL for Wirecast

The file is created with restrictive permissions. Do not copy it into a public Git repository, paste it into support tickets, or expose it to untrusted users.

### Reboot

```bash
sudo reboot
```

### Verify services

```bash
sudo systemctl status pipewire-system
sudo systemctl status wireplumber-system
sudo systemctl status rivendell
sudo systemctl status icecast2
sudo systemctl status rivapi
sudo systemctl status onair-linker
```

Some Rivolution service names may depend on the upstream installation. The included diagnostic utility reports the main expected services.

---

## Streaming with GlassGui

The installer prepares GlassGui configuration for the `rd` account, existing desktop users and future users.

### 1. Open GlassGui

From the desktop, open:

```text
Applications → GlassGui
```

The installer creates a wrapper so GlassGui connects to the shared Rivendell PipeWire/JACK audio graph.

### 2. Check the encoder settings

The generated defaults are:

| Setting | Value |
|---|---|
| Server type | Icecast2 |
| Server | `127.0.0.1` |
| Port | `8000` |
| Mount point | `/air` by default |
| Audio device | JACK |
| Codec | MP3 if available |
| Bitrate | 128 kbps |
| Sample rate | 48,000 Hz |
| Channels | Stereo |
| Stream name | On Air |

If you changed `ICECAST_MOUNT`, use the mount point you selected.

### 3. Start Rivendell playout

Use RDAdmin to check the audio card configuration. The installer expects card 0 to use JACK. Start playback in RDAirPlay.

### 4. Start the GlassGui encoder

Press **Start** in GlassGui.

The `onair-linker` service watches for GlassCoder inputs and automatically connects Rivendell playout left/right outputs to the corresponding encoder inputs. It checks repeatedly, so connections should be made shortly after GlassCoder starts.

### 5. Test the stream

The default stream URL is:

```text
http://SERVER_IP:8000/air
```

Replace `SERVER_IP` with the workstation's IP address. If you changed the mount point, replace `/air` accordingly.

### 6. Configure Wirecast

In Wirecast, configure the Web Stream destination using the Icecast stream URL and the appropriate audio format/settings.

The installer prints the exact stream URL at completion.

---

## Optional headless GlassCoder service

By default, the installer does not enable an always-on GlassCoder service. GlassGui is the expected interactive encoder workflow.

To enable the headless service during installation:

```bash
sudo ONAIR_HEADLESS_ENCODER=yes ./install-onair-ubuntu24.sh
```

When enabled:

- `glasscoder-onair.service` is enabled.
- GlassCoder runs as `rd`.
- It uses the shared PipeWire/JACK audio graph.
- It connects to the configured Icecast mount.
- GlassGui is configured to use a separate mount ending in `-gui`, preventing the two encoders from competing for the same mount point.

Check the service:

```bash
sudo systemctl status glasscoder-onair
```

Follow its logs:

```bash
sudo journalctl -u glasscoder-onair -f
```

Stop or disable it:

```bash
sudo systemctl disable --now glasscoder-onair
```

If you want the GUI workflow instead, ensure the headless service is disabled before starting GlassGui on its intended mount.

---

## Services, ports and paths

### Main services

| Service | Purpose |
|---|---|
| `rivendell` | Rivendell/Rivolution radio automation |
| `pipewire-system` | Shared PipeWire audio graph |
| `wireplumber-system` | PipeWire session/policy manager |
| `rivapi` | Rivolution API service |
| `icecast2` | Icecast streaming server |
| `onair-linker` | Automatic Rivendell-to-GlassCoder audio connections |
| `glasscoder-onair` | Optional headless encoder |

### Ports

| Port | Component | Purpose |
|---:|---|---|
| `8000/tcp` | Icecast2 | Stream endpoint and status page |

The script adds an UFW allow rule for TCP port `8000` only if UFW is installed and already active. It does not enable UFW itself.

The stream mount defaults to `/air`, so the default listener/source URL is:

```text
http://SERVER_IP:8000/air
```

### Important paths

| Path | Purpose |
|---|---|
| `/opt/rivolution-unified-installer` | Upstream Rivolution installer checkout |
| `/root/onair-credentials.txt` | Generated credentials |
| `/var/log/onair-install.log` | Installer log |
| `/etc/icecast2/icecast.xml` | Icecast configuration |
| `/etc/icecast2/icecast.xml.orig` | Original Icecast configuration backup |
| `/etc/default/icecast2` | Icecast service enable setting |
| `/etc/glasscoder/credentials` | GlassCoder source credentials |
| `/usr/local/bin/rd-jack-env` | Wrapper for commands using the `rd` audio graph |
| `/usr/local/bin/onair-linker` | Automatic audio linker script |
| `/usr/local/bin/onair-doctor` | Diagnostic utility |
| `/usr/local/bin/onair-pw-perms` | PipeWire socket permission helper |
| `/etc/systemd/system/onair-linker.service` | Audio linker service |
| `/etc/systemd/system/glasscoder-onair.service` | Optional headless encoder unit |
| `/etc/security/limits.d/99-audio.conf` | Audio real-time and memory-lock limits |
| `~/.glassgui/glassguirc` | Per-user GlassGui configuration |
| `~/etc/rivolution/patchbay.json` | Rivolution patchbay connections for the `rd` user |

---

## Diagnostics and troubleshooting

### Run the built-in diagnostic tool

```bash
sudo onair-doctor
```

It reports:

- Main service states
- PipeWire socket information
- Relevant processes
- JACK/PipeWire audio ports
- GlassCoder audio links
- GlassCoder's resolved JACK library
- Local Icecast HTTP response

### Check Icecast

```bash
sudo systemctl status icecast2
sudo tail -n 100 /var/log/icecast2/error.log
```

Check the local status endpoint:

```bash
curl -I http://127.0.0.1:8000/
```

### Check the audio graph

```bash
sudo -u rd env \
  PIPEWIRE_RUNTIME_DIR=/run/pipewire-system \
  PIPEWIRE_REMOTE=pipewire-0 \
  pw-link -o
```

List inputs:

```bash
sudo -u rd env \
  PIPEWIRE_RUNTIME_DIR=/run/pipewire-system \
  PIPEWIRE_REMOTE=pipewire-0 \
  pw-link -i
```

List links:

```bash
sudo -u rd env \
  PIPEWIRE_RUNTIME_DIR=/run/pipewire-system \
  PIPEWIRE_REMOTE=pipewire-0 \
  pw-link -l
```

### Check the linker service

```bash
sudo systemctl status onair-linker
sudo journalctl -u onair-linker -n 100 --no-pager
```

### Check GlassCoder

```bash
ldd /usr/bin/glasscoder | grep -i jack
glasscoder --list-codecs
```

The expected JACK library resolution is PipeWire's JACK compatibility library.

### Check installer log

```bash
sudo tail -n 200 /var/log/onair-install.log
```

### Common issues

**No audio meters in GlassGui**

- Confirm that Rivendell is playing audio.
- Confirm that GlassGui is using JACK.
- Run `sudo onair-doctor`.
- Check the `onair-linker` service.
- Inspect `patchbay.json` for the saved connections.
- Confirm that the GlassCoder inputs appear in the PipeWire/JACK graph.

**Icecast source connection fails**

- Check `icecast2` service status.
- Verify the source password in the root credentials file.
- Confirm the mount point.
- Check whether TCP port `8000` is listening.
- Inspect `/var/log/icecast2/error.log`.

**GlassCoder cannot access JACK**

- Check the `ldd` output for the JACK library.
- Confirm that the PipeWire system socket exists.
- Run GlassGui using the installed wrapper, not an unrelated binary path.
- Reboot after installation if the system audio services were not started in the expected order.

**Rivolution stops working after package changes**

Do not remove `pipewire-jack` or PipeWire. The installer explicitly marks `pipewire-jack` as held because Rivolution depends on it.

**No Internet access during installation**

Check the default route, gateway and VM network mode. The installer stops if it cannot reach GitHub.

---

## Security considerations

- Protect `/root/onair-credentials.txt` and `/etc/glasscoder/credentials`.
- Do not commit passwords, generated credentials or private configuration to GitHub.
- Use strong, unique passwords.
- Restrict access to Icecast administration.
- Use a firewall appropriate to your network.
- If the stream is public, configure HTTPS/TLS through a suitable reverse proxy or other supported deployment design.
- Do not expose Rivolution, PipeWire or internal control services directly to untrusted networks.
- Review the shared PipeWire socket permissions: the installer intentionally makes the system audio sockets accessible to local users.
- Review who has desktop login access and membership in the `audio` group.

The installer configures Icecast for HTTP on port `8000`; it does not configure TLS certificates or HTTPS itself.

---

## Updating and rerunning

The script checks whether Rivolution is already installed and skips its installation if the package is present. It also updates the upstream unified installer checkout when that directory already exists.

Rerunning the script is not a complete upgrade or rollback strategy. It rewrites several audio, GlassGui, Icecast and systemd configuration files. Back up configuration and credentials first, and review the script's changes before rerunning it on an established station.

---

## Backup and recovery

Back up at least:

```text
/root/onair-credentials.txt
/etc/icecast2/
/etc/glasscoder/
/etc/systemd/system/onair-linker.service
/etc/systemd/system/glasscoder-onair.service
/etc/systemd/system/pipewire-system.service.d/
/etc/systemd/system/rivendell.service.d/
/etc/security/limits.d/99-audio.conf
/usr/local/bin/onair-*
/usr/local/bin/rd-jack-env
```

Also back up your Rivendell database, audio library, station configuration and any custom playout assets using a backup procedure appropriate to your Rivolution/Rivendell deployment.

Store backups securely. Credentials must not be readable by untrusted users.

---

## Uninstallation and important warnings

The script does not provide an automated uninstall option.

Before removing anything:

1. Back up the Rivendell database, station configuration, audio library and credentials.
2. Identify which packages and services are used by other applications.
3. Review the systemd drop-ins and helper scripts created by the installer.
4. Review Icecast configuration and firewall rules.
5. Remove only ONAIR-specific files and services after confirming they are no longer required.

**Never run `apt remove pipewire-jack` or remove PipeWire as a cleanup step without understanding the dependency impact.** The script explicitly warns that removing these packages also removes Rivolution.

Do not blindly reset UFW or delete shared audio/network configuration on a multi-purpose machine.

---

## Upstream projects

This installer integrates third-party software. Consult the upstream projects for documentation, support and licensing:

- [Rivolution unified installer](https://github.com/anjeleno/rivolution-unified-installer)
- [Rivendell](https://github.com/RadioFreeAsia/rivendell)
- [GlassCoder / GlassGui](https://github.com/RadioFreeAsia)
- [Icecast](https://icecast.org/)
- [PipeWire](https://pipewire.org/)
- [FFmpeg](https://ffmpeg.org/)
- [Wirecast](https://www.telestream.net/wirecast/)

Each upstream project retains its own licence, trademarks and distribution terms. Verify the correct upstream repository and licence for each component before redistributing binaries or making licensing claims about this installer.

---

## Contributing

Contributions are welcome. Please include:

1. Ubuntu version and machine type tested.
2. Whether the system is a physical workstation or VM.
3. Audio device and PipeWire/JACK configuration details.
4. Installer environment variables used, with secrets removed.
5. Relevant service logs and `onair-doctor` output.
6. A clear description of the proposed change.

Do not publish passwords, credentials, private keys, station database exports or other sensitive information in issues or pull requests.

---

## Disclaimer

This installer automates configuration of Rivolution/Rivendell and several third-party audio and streaming components. It is provided as-is. Review the script, maintain backups and test the full broadcast chain before using it for a live station.
