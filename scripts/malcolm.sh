#!/bin/sh
# phenix image build script that adds Malcolm (https://github.com/idaholab/Malcolm), the network traffic
# analysis stack (Arkime, Zeek, Suricata, OpenSearch), to the kali-purple image. Needs
# scripts/atomic/nsm.sh first (nsm-capture-iface): `make kali-purple` passes both.
#
# The build is a chroot with no docker daemon, so Malcolm is staged here and installed by
# malcolm-install.service on first boot: it configures Malcolm unattended, sets up its authentication,
# loads or pulls its container images and starts it. Live capture runs on nsm-capture-iface's interface
# with Arkime, Zeek and Suricata; Suricata uses the Emerging Threats Open ruleset baked into Malcolm's
# image and refreshes it daily when the VM has network. Malcolm's web UI is https://<vm>/ (port 443);
# parseus moves to 8443 on this image. Two modes:
#  - offline: the overlay from scripts/malcolm-bundle.sh put Malcolm's source and its container images
#    (one docker archive) at /opt/malcolm-bundle; first boot loads them, no network.
#  - network (no bundle): the source is cloned here; first boot pulls about 15 GB from ghcr.io.
#
# Malcolm and parseus together want 8+ cores and 32 GB of RAM. Malcolm's OpenSearch heap is a quarter
# of the VM's memory (Malcolm's own default is half) to leave room for parseus's Elasticsearch.
#
# Login: the phenix nsm app sets MALCOLM_ADMIN_USER / MALCOLM_ADMIN_PASSWORD in /etc/phenix/nsm.env.
# Without it the user is admin with a random password, saved in /root/malcolm-admin-password.

set -ex

export DEBIAN_FRONTEND=noninteractive

# Bump the tag and its commit together.
MALCOLM_REPO="${MALCOLM_REPO:-https://github.com/idaholab/Malcolm.git}"
MALCOLM_REF="${MALCOLM_REF:-v26.10.0}"
MALCOLM_COMMIT="${MALCOLM_COMMIT:-36bb3a61217b8555bb9fe8918acd3b45927a5458}"
MALCOLM_DIR=/opt/malcolm
MALCOLM_USER=malcolm
MALCOLM_BUNDLE=/opt/malcolm-bundle

apt-get update
apt-get install -y docker.io docker-compose git ca-certificates curl jq openssl iproute2 \
  python3 python3-dotenv python3-ruamel.yaml python3-requests python3-psutil python3-colorama \
  python3-distro

rm -rf "$MALCOLM_DIR"
if [ -d "$MALCOLM_BUNDLE/malcolm" ]; then
  OFFLINE=1
  # The bundle must hold the release this script pins, or the images and the source disagree.
  read -r _ bundle_ref bundle_commit < "$MALCOLM_BUNDLE/BUNDLE_SOURCE"
  if [ "$bundle_ref" != "$MALCOLM_REF" ] || [ "$bundle_commit" != "$MALCOLM_COMMIT" ]; then
    echo "malcolm bundle is $bundle_ref ($bundle_commit), this image pins $MALCOLM_REF ($MALCOLM_COMMIT): run 'make malcolm-bundle' again" >&2
    exit 1
  fi
  ls "$MALCOLM_BUNDLE"/images/*.tar.gz >/dev/null
  mv "$MALCOLM_BUNDLE/malcolm" "$MALCOLM_DIR"
else
  OFFLINE=0
  git clone --depth 1 --branch "$MALCOLM_REF" "$MALCOLM_REPO" "$MALCOLM_DIR"
  test "$(git -C "$MALCOLM_DIR" rev-parse HEAD)" = "$MALCOLM_COMMIT"
fi

# Malcolm's containers run as the owner of its directory, which should not be root.
id "$MALCOLM_USER" >/dev/null 2>&1 || useradd --create-home --shell /bin/bash "$MALCOLM_USER"
usermod -aG docker "$MALCOLM_USER"
chown -R "$MALCOLM_USER:$MALCOLM_USER" "$MALCOLM_DIR"

# Host settings from Malcolm's Linux host configuration guide (docs/host-config-linux.md), which its
# installer would otherwise apply.
cat > /etc/sysctl.d/90-malcolm.conf <<'EOF'
fs.inotify.max_user_watches=131072
fs.inotify.max_queued_events=131072
fs.inotify.max_user_instances=512
vm.max_map_count=524288
vm.swappiness=1
vm.dirty_background_ratio=5
vm.dirty_ratio=10
vm.overcommit_memory=1
net.core.somaxconn=65535
EOF
cat > /etc/security/limits.d/90-malcolm.conf <<'EOF'
* soft nofile 65535
* hard nofile 65535
* soft memlock unlimited
* hard memlock unlimited
EOF

# First-boot install. Retry-safe: each step can run again, and the marker is written last.
cat > /usr/local/sbin/malcolm-first-install <<'WRAP'
#!/bin/sh
set -eu
dir=/opt/malcolm
user=malcolm
bundle_images=/opt/malcolm-bundle/images
marker=/var/lib/malcolm-phenix/installed
nsm_env=/etc/phenix/nsm.env
[ -e "$marker" ] && exit 0

nsm_get() { sed -n "s/^$1=//p" "$nsm_env" 2>/dev/null | tail -n 1; }
as_malcolm() { runuser -u "$user" -- "$@"; }

admin=$(nsm_get MALCOLM_ADMIN_USER)
admin=${admin:-admin}
if ! echo "$admin" | grep -Eq '^[A-Za-z][A-Za-z0-9._-]{0,31}$'; then
  echo "malcolm: bad MALCOLM_ADMIN_USER '$admin'" >&2
  exit 2
fi
password=$(nsm_get MALCOLM_ADMIN_PASSWORD)
if [ -z "$password" ]; then
  if [ ! -s /root/malcolm-admin-password ]; then
    (umask 077; openssl rand -base64 18 > /root/malcolm-admin-password)
  fi
  password=$(cat /root/malcolm-admin-password)
fi
hash=$(printf '%s' "$password" | openssl passwd -6 -stdin)

if iface=$(/usr/local/sbin/nsm-capture-iface); then
  capture=true
else
  echo "malcolm: no capture interface found; live capture stays off (upload PCAPs instead)" >&2
  capture=false
  iface=""
fi

# A quarter of RAM for OpenSearch's heap, 4 to 31 GB: parseus's Elasticsearch shares the VM.
mem_gb=$(awk '/^MemTotal:/ {print int($2 / 1048576)}' /proc/meminfo)
os_gb=$((mem_gb / 4))
if [ "$os_gb" -lt 4 ]; then os_gb=4; fi
if [ "$os_gb" -gt 31 ]; then os_gb=31; fi
os_memory="${os_gb}g"

# Malcolm's documented scripted configuration: export its defaults, set the live-capture and rule-update
# options, import them back (docs/malcolm-config.md).
settings=$(mktemp --suffix=.json)
chown "$user" "$settings"
cd "$dir"
as_malcolm ./scripts/configure --dry-run --non-interactive --skip-splash --defaults \
  --export-malcolm-config-file "$settings"
jq --argjson capture "$capture" --arg iface "$iface" --arg os_memory "$os_memory" '
  .configuration.captureLiveNetworkTraffic = $capture
  | .configuration.pcapIface = (if $capture then [$iface] else [] end)
  | .configuration.liveArkime = $capture
  | .configuration.liveZeek = $capture
  | .configuration.liveSuricata = $capture
  | .configuration.pcapNetSniff = false
  | .configuration.pcapTcpDump = false
  | .configuration.suricataRuleUpdate = true
  | .configuration.malcolmRestartPolicy = "unless-stopped"
  | .configuration.osMemory = $os_memory
' "$settings" > "$settings.new"
mv "$settings.new" "$settings"
chown "$user" "$settings"
as_malcolm ./scripts/configure --non-interactive --skip-splash --import-malcolm-config-file "$settings"
rm -f "$settings"

as_malcolm ./scripts/auth_setup --auth-noninteractive \
  --auth-method basic \
  --auth-admin-username "$admin" \
  --auth-admin-password-openssl "$hash" \
  --auth-arkime-password "$(openssl rand -hex 24)" \
  --auth-generate-webcerts \
  --auth-generate-fwcerts \
  --auth-generate-opensearch-internal-creds \
  --auth-generate-netbox-passwords \
  --auth-generate-valkey-password \
  --auth-generate-postgres-password \
  --auth-generate-keycloak-db-password

if ls "$bundle_images"/*.tar.gz >/dev/null 2>&1; then
  for archive in "$bundle_images"/*.tar.gz; do
    docker load -i "$archive"
  done
else
  as_malcolm docker compose --profile malcolm pull
fi
as_malcolm ./scripts/start --quiet
# Docker holds the loaded images now; free the archives' ~7 GB.
rm -rf "$bundle_images"

# The app's password has done its job; keep it out of the image's files.
sed -i '/^MALCOLM_ADMIN_PASSWORD=/d' "$nsm_env" 2>/dev/null || true
mkdir -p "$(dirname "$marker")"
touch "$marker"
WRAP
chmod 0755 /usr/local/sbin/malcolm-first-install

if [ "$OFFLINE" = 1 ]; then
  UNIT_AFTER="After=docker.service phenix.service parseus-install.service"
  UNIT_WANTS=""
else
  UNIT_AFTER="After=network-online.target docker.service phenix.service parseus-install.service"
  UNIT_WANTS="Wants=network-online.target"
fi
cat > /etc/systemd/system/malcolm-install.service <<UNIT
[Unit]
Description=Malcolm first-boot install
$UNIT_AFTER
$UNIT_WANTS
Requires=docker.service
ConditionPathExists=!/var/lib/malcolm-phenix/installed
StartLimitIntervalSec=0

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/malcolm-first-install
# Docker or registry not ready yet: retry with growing delay (15s, up to 10min).
Restart=on-failure
RestartSec=15
RestartSteps=6
RestartMaxDelaySec=600
TimeoutStartSec=infinity
StandardOutput=journal
StandardError=journal
SyslogIdentifier=malcolm-install

[Install]
WantedBy=multi-user.target
UNIT
systemctl enable malcolm-install.service docker.service
