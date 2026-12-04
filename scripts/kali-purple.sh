#!/bin/sh
# phenix image build script for Kali Purple (defensive Kali) plus parseus, Suricata with the Emerging
# Threats Open ruleset, and PEAT. Needs scripts/atomic/nsm.sh (nsm-capture-iface) and scripts/malcolm.sh
# (Malcolm) first: `make kali-purple` passes all three. Malcolm's web UI takes port 443, so parseus's
# listens on PARSEUS_HTTPS_PORT (8443) and PARSEUS_HTTP_PORT (8080). The phenix nsm app
# (sceptre-phenix-apps) sets the capture interface, Malcolm's login and the parseus options per experiment
# through /etc/phenix/nsm.env; without it this image's defaults apply.
# Nothing here needs a running docker daemon (the build is a chroot); parseus itself is
# installed on first boot by parseus-install.service. Two modes:
#  - offline: the overlay from scripts/parseus-bundle.sh put parseus's bundle (source + container
#    image archives) at /opt/parseus-bundle; first boot runs `install --method bundle`, no network.
#  - network (no bundle): the source is cloned to /opt/parseus-src; first boot builds/pulls images.

set -ex

export DEBIAN_FRONTEND=noninteractive

# Parseus source to stage, and the integrations its first-boot install enables. zeek (Modbus/DNP3 deep
# packet inspection) needs parseus v2026.12.01 or later, and uses CISA's icsnpp-modbus for Modbus from the
# release after it; set PARSEUS_INTEGRATIONS empty to leave it off.
PARSEUS_REPO="${PARSEUS_REPO:-https://github.com/sandialabs/parseus.git}"
PARSEUS_REF="${PARSEUS_REF:-main}"
PARSEUS_INTEGRATIONS="${PARSEUS_INTEGRATIONS-zeek}"
case "$PARSEUS_INTEGRATIONS" in
  *[!a-z,]*) echo "PARSEUS_INTEGRATIONS must be a comma-separated list such as zeek or gpib,zeek" >&2; exit 1 ;;
esac
PARSEUS_HTTP_PORT="${PARSEUS_HTTP_PORT:-8080}"
PARSEUS_HTTPS_PORT="${PARSEUS_HTTPS_PORT:-8443}"
for port in "$PARSEUS_HTTP_PORT" "$PARSEUS_HTTPS_PORT"; do
  case "$port" in
    ""|*[!0-9]*|0*|443) echo "PARSEUS_HTTP_PORT and PARSEUS_HTTPS_PORT must be ports other than 443 (Malcolm's)" >&2; exit 1 ;;
  esac
  if [ "$port" -gt 65535 ]; then echo "port $port is out of range" >&2; exit 1; fi
done
PARSEUS_SRC=/opt/parseus-src
PARSEUS_BUNDLE=/opt/parseus-bundle

apt-get update

# Kali Purple = xfce desktop + purple theme/menu (kali-themes-purple, kali-menu-purple) + defensive tools.
apt-get install -y kali-desktop-xfce kali-themes-purple kali-menu-purple suricata suricata-update \
  tcpdump wireshark jq kali-grant-root ntpsec dos2unix zip unzip tree nano
# Parseus runs as a docker compose stack.
apt-get install -y docker.io docker-compose python3 openssl git ca-certificates curl

# Kali Linux uses ntpsec (a hardened fork of NTP) instead of ntp, and comes installed with it by default.
# This is problematic from a SCEPTRE perspective, since the ntp app just assumes everything uses NTP, and
# injects /etc/ntp.conf on all Linux systems. To work around this, make ntpsec's configuration a symlink
# to /etc/ntp.conf, so it uses the NTP configuration injected by SCEPTRE.
mv /etc/ntpsec/ntp.conf /etc/ntpsec/ntp.conf.bak
ln -s /etc/ntp.conf /etc/ntpsec/ntp.conf
systemctl enable ntpsec

dpkg-reconfigure kali-grant-root

# Suricata: the Emerging Threats Open ruleset (suricata-update's et/open source, with ET's own
# enabled/disabled choices), fetched at build time and refreshed daily when the VM has network. It sniffs
# nsm-capture-iface's interface; Kali disables network services by default, so enable it.
suricata-update update-sources
suricata-update enable-source et/open
suricata-update --no-reload
cat > /usr/local/sbin/suricata-nsm-start <<'EOF'
#!/bin/sh
set -eu
exec /usr/bin/suricata -D --af-packet="$(/usr/local/sbin/nsm-capture-iface)" \
  -c /etc/suricata/suricata.yaml --pidfile /run/suricata.pid
EOF
chmod 0755 /usr/local/sbin/suricata-nsm-start
mkdir -p /etc/systemd/system/suricata.service.d
cat > /etc/systemd/system/suricata.service.d/nsm.conf <<'EOF'
[Unit]
After=phenix.service
[Service]
ExecStart=
ExecStart=/usr/local/sbin/suricata-nsm-start
EOF
cat > /etc/systemd/system/suricata-update.service <<'EOF'
[Unit]
Description=Refresh Suricata rules (Emerging Threats Open)
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/bin/suricata-update --reload-command "systemctl reload suricata"
EOF
cat > /etc/systemd/system/suricata-update.timer <<'EOF'
[Unit]
Description=Daily Suricata rule refresh
[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true
[Install]
WantedBy=timers.target
EOF
systemctl enable suricata.service suricata-update.timer

if [ -f "$PARSEUS_BUNDLE/manage_parseus.py" ]; then
  OFFLINE=1
  PARSEUS_CMD="$PARSEUS_BUNDLE/manage_parseus.py install --method bundle"
else
  # Stage parseus source (idempotent).
  OFFLINE=0
  PARSEUS_CMD="$PARSEUS_SRC/manage_parseus.py install"
  rm -rf "$PARSEUS_SRC"
  git clone --depth 1 --branch "$PARSEUS_REF" "$PARSEUS_REPO" "$PARSEUS_SRC"
fi

# PEAT (Sandia Process Extraction and Analysis Tool, GPL-3.0), installed at build time so first boot
# needs no network. Every asset is pinned by sha256; bump PEAT_VERSION and the hashes together.
#  - x86_64: the release's self-contained binary (tarball with the man page).
#  - other arches (arm64): the release's pure-Python wheel in a venv. PEAT needs Python < 3.14 and
#    Kali's python3 is 3.14, so it uses python3.13. pip pulls PEAT's dependencies from PyPI.
# ponytail: python3.13 leaves Kali rolling eventually; switch arm64 to the release's peat_linux_arm64
# binary (sandialabs/PEAT#113) once a release ships it.
PEAT_VERSION="${PEAT_VERSION:-v2026.9.2}"
PEAT_SHA256="${PEAT_SHA256:-b3675d450429e284422a2c52521ab55410cc1daa0c6dcc58b57ac25175785666}"
# v2026.9.2's wheel was built just before the tag, so it carries a pre-tag version string (2026.2.11.dev40).
PEAT_WHEEL="${PEAT_WHEEL:-peat-2026.2.11.dev40+gf4bdc81-py3-none-any.whl}"
PEAT_WHEEL_SHA256="${PEAT_WHEEL_SHA256:-4eadbbd0f11654a16b6dc0cbe4cd5171aebeb3965b43fd3e9dede49a56af0184}"
PEAT_MAN_SHA256="${PEAT_MAN_SHA256:-5781b2b0640ce315c32e302ace6cc7e3a3d819864b3d7b1747e2b79b9c8d440d}"
PEAT_URL="https://github.com/sandialabs/PEAT/releases/download/$PEAT_VERSION"
PEAT_TMP=$(mktemp -d)
if [ "$(uname -m)" = x86_64 ]; then
  curl -fsSL -o "$PEAT_TMP/peat.tgz" "$PEAT_URL/peat_linux_$PEAT_VERSION.tgz"
  echo "$PEAT_SHA256  $PEAT_TMP/peat.tgz" | sha256sum -c -
  tar -xzf "$PEAT_TMP/peat.tgz" -C "$PEAT_TMP"
  install -m 0755 "$PEAT_TMP/peat_linux/peat" /usr/local/bin/peat
  install -D -m 0644 "$PEAT_TMP/peat_linux/peat.1" /usr/local/share/man/man1/peat.1
else
  apt-get install -y python3.13-venv
  curl -fsSL -o "$PEAT_TMP/$PEAT_WHEEL" "$PEAT_URL/$PEAT_WHEEL"
  curl -fsSL -o "$PEAT_TMP/peat.1" "$PEAT_URL/peat.1"
  printf '%s  %s\n%s  %s\n' "$PEAT_WHEEL_SHA256" "$PEAT_TMP/$PEAT_WHEEL" "$PEAT_MAN_SHA256" "$PEAT_TMP/peat.1" | sha256sum -c -
  rm -rf /opt/peat
  python3.13 -m venv /opt/peat
  /opt/peat/bin/pip install --no-cache-dir "$PEAT_TMP/$PEAT_WHEEL"
  ln -sf /opt/peat/bin/peat /usr/local/bin/peat
  install -D -m 0644 "$PEAT_TMP/peat.1" /usr/local/share/man/man1/peat.1
fi
rm -rf "$PEAT_TMP"
peat --version

# First-boot install (network mode needs network to build/pull container images). parseus-first-install is
# retry-safe: a failed install leaves runtime markers (and possibly docker volumes) but no manifest,
# which parseus then rejects as "already installed". The wrapper removes only the two regenerable
# rendered compose markers, so install resumes; it never touches config/secrets (parseus keeps
# existing env values), certs or docker volumes, and re-running install over them is idempotent.
#
# The wrapper also writes the install's config file: integrations (the phenix nsm app's
# PARSEUS_INTEGRATIONS, else the one baked here), Zeek's interface from nsm-capture-iface, the web UI's
# ports (nsm.env's PARSEUS_HTTP_PORT / PARSEUS_HTTPS_PORT, else the ones baked here) and, when the app
# gives PARSEUS_ADDRESS, the web UI on that address instead of 127.0.0.1 only.
cat > /usr/local/sbin/parseus-first-install <<'WRAP'
#!/bin/sh
set -eu
state=/var/lib/parseus
[ -e "$state/state/current_manifest.json" ] && exit 0
if [ -e "$state/runtime/compose.runtime.yaml" ] && [ -e "$state/runtime/compose.images.yaml" ]; then
  echo "parseus: previous install did not finish; clearing its runtime markers to resume"
  rm -f "$state/runtime/compose.runtime.yaml" "$state/runtime/compose.images.yaml"
fi

nsm_env=/etc/phenix/nsm.env
nsm_get() { sed -n "s/^$1=//p" "$nsm_env" 2>/dev/null | tail -n 1; }
integrations=@PARSEUS_INTEGRATIONS@
if grep -q '^PARSEUS_INTEGRATIONS=' "$nsm_env" 2>/dev/null; then
  integrations=$(nsm_get PARSEUS_INTEGRATIONS)
fi
case "$integrations" in
  *[!a-z,]*) echo "parseus: bad PARSEUS_INTEGRATIONS '$integrations'" >&2; exit 2 ;;
esac
http_port=$(nsm_get PARSEUS_HTTP_PORT)
http_port=${http_port:-@PARSEUS_HTTP_PORT@}
https_port=$(nsm_get PARSEUS_HTTPS_PORT)
https_port=${https_port:-@PARSEUS_HTTPS_PORT@}
for port in "$http_port" "$https_port"; do
  case "$port" in
    *[!0-9]*|0*|443) echo "parseus: bad port '$port' (443 is Malcolm's)" >&2; exit 2 ;;
  esac
  if [ "$port" -gt 65535 ]; then echo "parseus: bad port '$port'" >&2; exit 2; fi
done
address=$(nsm_get PARSEUS_ADDRESS)
if [ -n "$address" ] && ! echo "$address" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; then
  echo "parseus: bad PARSEUS_ADDRESS '$address'" >&2
  exit 2
fi

cfg=/etc/phenix/parseus-install.ini
umask 077
{
  echo "[install]"
  [ -n "$integrations" ] && echo "integrations = $integrations"
  printf '[nginx]\nhttp_port = %s\nhttps_port = %s\n' "$http_port" "$https_port"
  if [ -n "$address" ]; then
    printf 'http_bind = 0.0.0.0\nhttps_bind = 0.0.0.0\n'
    printf '[network]\npublic_url = https://%s:%s/\nhealth_host = 127.0.0.1\nhttps_port = %s\n' \
      "$address" "$https_port" "$https_port"
    printf '[certificates]\nsan_dns = localhost\nsan_ips = 127.0.0.1,%s\n' "$address"
    printf '[env.production]\nDJANGO_ALLOWED_HOSTS = %s,localhost,127.0.0.1\n' "$address"
    printf 'DJANGO_CSRF_TRUSTED_ORIGINS = https://%s:%s,https://localhost:%s,https://127.0.0.1:%s\n' \
      "$address" "$https_port" "$https_port" "$https_port"
  fi
  case ",$integrations," in
    *,zeek,*)
      if iface=$(/usr/local/sbin/nsm-capture-iface); then
        printf '[env.ingestor]\nZEEK_IFACE = %s\n' "$iface"
      else
        echo "parseus: no capture interface found; Zeek keeps parseus's default (eth0)" >&2
      fi
      ;;
  esac
} > "$cfg"

exec /usr/bin/python3 "$@" --config "$cfg"
WRAP
sed -i -e "s/@PARSEUS_INTEGRATIONS@/'$PARSEUS_INTEGRATIONS'/" -e "s/@PARSEUS_HTTP_PORT@/$PARSEUS_HTTP_PORT/" \
  -e "s/@PARSEUS_HTTPS_PORT@/$PARSEUS_HTTPS_PORT/" /usr/local/sbin/parseus-first-install
chmod 0755 /usr/local/sbin/parseus-first-install

if [ "$OFFLINE" = 1 ]; then
  UNIT_AFTER="After=docker.service phenix.service"
  UNIT_WANTS=""
  # The bundle is installed; free the ~2 GB of image archives (docker holds the loaded images).
  UNIT_POST="ExecStartPost=/bin/rm -rf $PARSEUS_BUNDLE/images"
else
  UNIT_AFTER="After=network-online.target docker.service phenix.service"
  UNIT_WANTS="Wants=network-online.target"
  UNIT_POST=""
fi
cat > /etc/systemd/system/parseus-install.service <<UNIT
[Unit]
Description=Parseus first-boot install
$UNIT_AFTER
$UNIT_WANTS
Requires=docker.service
ConditionPathExists=!/var/lib/parseus/state/current_manifest.json
StartLimitIntervalSec=0

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/parseus-first-install $PARSEUS_CMD
$UNIT_POST
# Docker or registry not ready yet: retry with growing delay (15s, up to 10min).
Restart=on-failure
RestartSec=15
RestartSteps=6
RestartMaxDelaySec=600
TimeoutStartSec=infinity
StandardOutput=journal
StandardError=journal
SyslogIdentifier=parseus-install

[Install]
WantedBy=multi-user.target
UNIT
systemctl enable parseus-install.service docker.service
