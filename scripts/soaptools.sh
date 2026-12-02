#!/bin/bash

set -ex
set -o pipefail

# Same mirror the image was bootstrapped from (make UBUNTU_MIRROR=...)
MIRROR=$(awk '$1 == "deb" {print $2; exit}' /etc/apt/sources.list)
MIRROR=${MIRROR:-http://us.archive.ubuntu.com/ubuntu}
cat > /etc/apt/sources.list.d/updates.list <<EOF
deb $MIRROR jammy-backports main restricted universe multiverse
deb $MIRROR jammy-updates main restricted universe multiverse
deb $MIRROR jammy-security main restricted universe multiverse
EOF
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y --install-recommends xubuntu-core epiphany-browser wireshark-gtk python3-pip python-is-python3 micro

# install python dependencies for soap demo tools
pip3 install python-snap7==1.3 dnp3-python==0.2.3b3

# Install filebeat and zeek for soap scorch demo
# if you are behind a proxy and get certificate errors, change `curl` to `curl --insecure`
curl -fL --retry 3 -O https://artifacts.elastic.co/downloads/beats/filebeat/filebeat-7.17.21-amd64.deb
dpkg -i filebeat-7.17.21-amd64.deb

## uncomment the lines below if your are behind a proxy and get certificate errors with apt
# sudo tee /etc/apt/apt.conf.d/99-no-verify  <<EOF
# Acquire::https::Verify-Peer "false";
# Acquire::https::Verify-Host "false";
# EOF

echo 'deb http://download.opensuse.org/repositories/security:/zeek/xUbuntu_22.04/ /' | tee /etc/apt/sources.list.d/security:zeek.list

# if you are behind a proxy and get certificate errors, change `curl` to `curl --insecure`
curl -fsSL --retry 3 https://download.opensuse.org/repositories/security:zeek/xUbuntu_22.04/Release.key | gpg --dearmor | tee /etc/apt/trusted.gpg.d/security_zeek.gpg > /dev/null
apt update
DEBIAN_FRONTEND=noninteractive apt install zeek-lts -y

# install msfconsole for soap demo
set -e
# if you are behind a proxy and get certificate errors, change `curl` to `curl --insecure`
curl -fL --retry 3 https://raw.githubusercontent.com/rapid7/metasploit-omnibus/master/config/templates/metasploit-framework-wrappers/msfupdate.erb | bash

apt clean
