#!/bin/sh

set -ex

export LC_ALL=C
export DEBIAN_FRONTEND=noninteractive
export PIP_DISABLE_PIP_VERSION_CHECK=1

export UBUNTU_MIRROR="${UBUNTU_MIRROR:-"http://archive.ubuntu.com/ubuntu/"}"
[ ! -f /etc/apt/sources.list ] || mv /etc/apt/sources.list /etc/apt/sources.list_backup
# 24.04+ may list the same archive in deb822 form, which would clash with the list below
[ ! -f /etc/apt/sources.list.d/ubuntu.sources ] || mv /etc/apt/sources.list.d/ubuntu.sources /etc/apt/ubuntu.sources_backup
. /etc/os-release
cat <<EOF >> /etc/apt/sources.list
deb [arch=amd64] ${UBUNTU_MIRROR} ${VERSION_CODENAME} main restricted universe multiverse
deb [arch=amd64] ${UBUNTU_MIRROR} ${VERSION_CODENAME}-updates main restricted universe multiverse
deb [arch=amd64] ${UBUNTU_MIRROR} ${VERSION_CODENAME}-security main restricted universe multiverse
EOF

# Ubuntu 26.04 (resolute) differences from 22.04 (jammy):
# - the bennu release's unsuffixed debs are built for 22.04; 26.04 has its own, suffixed _ubuntu26.04
# - ntp is gone; ntpsec replaces it (and reads /etc/ntpsec/ntp.conf, see below)
# - pip refuses the system Python (PEP 668) and cannot upgrade apt's Python packages,
#   and CMake 4 needs a policy floor to build pyhelics
BENNU_RELEASE_URL="${BENNU_RELEASE_URL:-"https://github.com/sandialabs/sceptre-bennu/releases/latest/download"}"
if [ "$VERSION_ID" = "22.04" ]; then
    DEB_SUFFIX=""
    NTP=ntp
else
    DEB_SUFFIX="_ubuntu${VERSION_ID}"
    NTP=ntpsec
    # pip cannot upgrade apt's Python packages (no RECORD file), so install beside them
    export PIP_IGNORE_INSTALLED=1
fi
export PIP_BREAK_SYSTEM_PACKAGES=1
export CMAKE_POLICY_VERSION_MINIMUM=3.5

# Set default timezone to UTC
ln -fs /usr/share/zoneinfo/Etc/UTC /etc/localtime
# ln -fs /usr/share/zoneinfo/America/Denver /etc/localtime

apt-get update

apt-get install -y --no-install-recommends -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" apt-utils apt-transport-https

# man pages. They only add ~10-20MB to the image size.
apt-get install -y --no-install-recommends -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" man-db manpages-dev

# NOTE: the phenix ntp app by default will configure ntp on clients by injecting /etc/ntp.conf
# However, ntp isn't installed by default anymore on ubuntu. Therefore, we install it here.
apt-get install -y --no-install-recommends -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" libzmq5-dev collectd ftp pv python3 python3-pip python3-setuptools python3-twisted python3-wheel python3-ipython socat tcpdump tmux telnet vsftpd wget git nano vim jq $NTP ca-certificates libusb-1.0-0 unzip libssl3 python3-dev cmake ninja-build libboost-dev

# Install build dependencies to aid development. If a smaller image is needed, comment out this line.
apt-get install -y --no-install-recommends -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" gcc g++ build-essential make libunwind-dev libunwind8

PREFIX=${PREFIX:-/usr/local}
export ZMQ_PREFIX=${PREFIX}
export ZMQ_DRAFT_API=1

# NOTE: bennu and pybennu come from GitHub releases which are built by GitHub Actions (CI/CD pipeline)
# Install helics and libzmq for pybennu
wget "${BENNU_RELEASE_URL}/helics_3.6.1-1_amd64${DEB_SUFFIX}.deb" -O /tmp/helics.deb
apt-get install -y /tmp/helics.deb
rm -f /tmp/helics.deb

wget "${BENNU_RELEASE_URL}/libzmq_4.3.5-1_amd64${DEB_SUFFIX}.deb" -O /tmp/libzmq.deb
apt-get install -y /tmp/libzmq.deb
rm -f /tmp/libzmq.deb

# bennu (C++)
wget "${BENNU_RELEASE_URL}/bennu${DEB_SUFFIX}.deb" -O /tmp/bennu.deb
apt-get install -y /tmp/bennu.deb
rm -f /tmp/bennu.deb

# pybennu (Python)
wget "${BENNU_RELEASE_URL}/pybennu-6.0.0-py3-none-any.whl" -O /tmp/pybennu-6.0.0-py3-none-any.whl
pip install /tmp/pybennu-6.0.0-py3-none-any.whl
rm -f /tmp/pybennu-6.0.0-py3-none-any.whl

# Cleanup
apt-get autoremove -y -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold"

# install labjack libraries for pybennu-siren
# NOTE: pushd/popd cannot be used here due to the fact this isn't bash
PREV="$(pwd)"
mkdir -p /tmp/labjack
cd /tmp/labjack
wget -q https://files.labjack.com/installers/LJM/Linux/x64/beta/LabJack-LJM_2025-02-12.zip -O labjack.zip
unzip labjack.zip
./labjack_ljm_installer.run --noprogress --nox11 --accept --nodiskspace || true
cd "$PREV"
rm -rf /tmp/labjack

# Set sticky bit on brash binary
brash=$(which bennu-brash)
if ! [ -z "$brash" ]
then
    chmod u+s $brash
fi

# Configure FTP service and allow "sceptre" user
sed -i 's/pam_service_name=vsftpd/pam_service_name=ftp/g' /etc/vsftpd.conf
echo "sceptre" >> /etc/vsftpd.allowed_users
cat <<EOF >> /etc/vsftpd.conf
write_enable=YES
file_open_mode=0777
local_umask=022
chroot_local_user=YES
allow_writeable_chroot=YES
userlist_deny=NO
userlist_enable=YES
userlist_file=/etc/vsftpd.allowed_users
EOF

# Add "sceptre" user, set their login shell to Brash
adduser sceptre --UID 1001 --gecos "" --shell /usr/bin/bennu-brash --disabled-login || true
echo "sceptre:sceptre" | chpasswd

# The ntp phenix app assumes ntpd, can't differentate when to use timesyncd
# Therefore, for compatibility use the "old" way of ntpd instead.
# https://serverfault.com/a/1016367
# ntpsec conflicts with (and removes) systemd-timesyncd, so it may not be there to disable.
systemctl disable systemd-timesyncd || true
systemctl enable "$NTP"
# phenix injects /etc/ntp.conf, where ntpd reads it; point ntpsec at the same file.
if [ "$NTP" = ntpsec ]; then
    mv /etc/ntpsec/ntp.conf /etc/ntp.conf
    ln -s /etc/ntp.conf /etc/ntpsec/ntp.conf
    mkdir -p /var/lib/ntp
    chown ntpsec:ntpsec /var/lib/ntp
fi

# 26.04 builds the initramfs with dracut, which leaves out the e1000 NIC driver. The NIC then
# appears late, and the phenix startup script can run before it exists and set no address.
if command -v dracut > /dev/null; then
    echo 'add_drivers+=" e1000 virtio_net "' > /etc/dracut.conf.d/90-phenix-nic.conf
    update-initramfs -u -k all
fi

# Aliases for common pybennu commands
cat << EOF >> "/root/.bash_aliases"
alias prun='pybennu-power-solver start'
alias pstart='pybennu-power-solver start -d'
alias pstop='pybennu-power-solver stop'
alias prestart='pybennu-power-solver restart -d'
alias plogs='tail -f /var/log/bennu-pybennu.*'
alias preset='pybennu-power-solver stop;rm -f /var/log/bennu-pybennu.*'
alias pconf='vim /etc/sceptre/config.ini'
alias pyconf='vim /etc/sceptre/*.yaml'
EOF

# Ensure /etc is owned by root
# This fixes funkyness if overlay files on the host running the build aren't owned by root
chown -R root:root /etc

apt-get -y clean || true
