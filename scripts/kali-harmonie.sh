#!/bin/sh
# phenix image build script for a customized Kali Linux image for the HARMONIE-SPS LDRD

set -ex

export DEBIAN_FRONTEND=noninteractive

apt-get update

apt-get install -y scapy python3-pip python3-all python3-dev python3-doc python3-venv python3-crcmod python3-wheel python3-setuptools pybind11-dev python3-pybind11 cmake gcc g++
# Kali's python3 is externally managed (PEP 668), and this is a single-purpose image.
pip3 install --break-system-packages helics python-dateutil elasticsearch~=7.17

# pyopendnp3's last release (0.1.0, 2020) bundles pybind11 2.3, which does not build against Python 3.11 or
# later, and asks for CMake 2.8, which CMake 4 refuses. Build it against Kali's own pybind11 (pybind11-dev),
# with CMake's policy floor raised for its bundled opendnp3.
PYOPENDNP3_SHA256=1032d749548cf0bc44eaafe0b07db39d6019a83815e29cea417cbbefb351d83e
PYOPENDNP3_TMP=$(mktemp -d)
pip3 download --no-deps --no-binary :all: -d "$PYOPENDNP3_TMP" pyopendnp3==0.1.0
echo "$PYOPENDNP3_SHA256  $PYOPENDNP3_TMP/pyopendnp3-0.1.0.tar.gz" | sha256sum -c -
tar -xzf "$PYOPENDNP3_TMP/pyopendnp3-0.1.0.tar.gz" -C "$PYOPENDNP3_TMP"
sed -i 's|^add_subdirectory(deps/pybind11)$|find_package(pybind11 CONFIG REQUIRED)|' "$PYOPENDNP3_TMP/pyopendnp3-0.1.0/CMakeLists.txt"
grep -q '^find_package(pybind11 CONFIG REQUIRED)$' "$PYOPENDNP3_TMP/pyopendnp3-0.1.0/CMakeLists.txt"
CMAKE_POLICY_VERSION_MINIMUM=3.5 pip3 install --break-system-packages --no-build-isolation "$PYOPENDNP3_TMP/pyopendnp3-0.1.0"
python3 -c 'import pydnp3'
rm -rf "$PYOPENDNP3_TMP"

apt-get install -y firefox-esr kali-desktop-xfce kali-linux-default tcpdump nmap wireshark jq kali-grant-root dos2unix zip unzip tree nano arping

# Kali Linux uses ntpsec (a hardened fork of NTP) instead of ntp, and comes installed with it by default.
# This is problematic from a SCEPTRE perspective, since the ntp app just assumes everything uses NTP, and
# injects /etc/ntp.conf on all Linux systems. To work around this, make ntpsec's configuration a symlink
# to /etc/ntp.conf, so it uses the NTP configuration injected by SCEPTRE.
mv /etc/ntpsec/ntp.conf /etc/ntpsec/ntp.conf.bak
ln -s /etc/ntp.conf /etc/ntpsec/ntp.conf
systemctl enable ntpsec

dpkg-reconfigure kali-grant-root

echo "root:toor" | chpasswd
