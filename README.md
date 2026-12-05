# Images

[![image-build](https://github.com/sandialabs/sceptre-phenix-images/actions/workflows/image-build.yml/badge.svg)](https://github.com/sandialabs/sceptre-phenix-images/actions/workflows/image-build.yml) [![release-cleanup](https://github.com/sandialabs/sceptre-phenix-images/actions/workflows/release-cleanup.yml/badge.svg)](https://github.com/sandialabs/sceptre-phenix-images/actions/workflows/release-cleanup.yml)

This repository contains configuration files, overlays, and scripts used by
`phenix image`, a tool used to quickly generate debian-based qcow2 VM images.
`phenix image` is a wrapper of the [vmdb2](https://vmdb2.liw.fi/) tool which,
in turn, is a wrapper of qemu-img, parted, kpartx, and debootstrap.

> [!TIP]
> Run `phenix image -h` to see additional help and options

## How It Works

Images configs are stored inside the phenix database in the `yaml` format. The
yaml configs are used as input to create a final `.vmdb` config which is passed
to the `vmdb2` tool inside the phenix container and used to build the image.

VM images can be built by `phenix image` using one of 3 methods:

### 1. From scratch

> [!IMPORTANT]
> This is the normal method for building images

First create the image config with optional overlays/scripts, then build it:

```bash
phenix image create -T ./scripts/foobar.sh -r focal -f qcow2 -c foo
phenix image build -o . -c -x foo
```

### 2. From a previously-created image config (e.g. `foo.yml`)

> [!NOTE]
> This can be useful when moving image configs to different locations.
> You can extract an image config from the phenix datastore using
> the command: `phenix cfg get image/foo -p > foo.yml`

First ingest the config into the phenix database, then build:

```bash
phenix cfg create ./configs/foo.yml
phenix image build -o . -c -x foo
```

### 3. From a previously-created vmdb config (e.g. `foo.vmdb`)

> [!NOTE]
> This can be useful if you need to edit the .vmdb config manually
> because the image .vmdb template doesn't have what you need. An
> example would be using a different disk partitioning setup for using
> UEFI boot.

Build the image directly:

```bash
phenix image build -o . -c -x ./configs/foo.vmdb
```

## Pre-Built Images

Pre-built qcow2 images are available as
[Packages](https://github.com/orgs/sandialabs/packages?repo_name=sceptre-phenix-images).
They are stored in OCI registry format (due to size constraints) and require
the [oras](https://oras.land/docs/installation) client to download. Once you
have the oras client installed you can download with a command like:

```bash
oras pull ghcr.io/sandialabs/sceptre-phenix-images/bennu.qc2:latest
```

> [!NOTE]
> This example will download the latest version of bennu.qc2 to your current
> working directory

> [!IMPORTANT]
> Images are built weekly and saved for 90 days. View the
> [Github workflow](./.github/workflows/image-build.yml)
> for the details on how images are built.

## Default packages

Inside the
[core phenix code](https://github.com/sandialabs/sceptre-phenix/blob/7dbc8d8f49005499fa01a87569539050251e5c6c/src/go/api/image/constants.go#L149),
some default packages are automatically added to the packages list for
installation via apt:

- Default packages:
  * curl
  * ethtool
  * ncat
  * net-tools
  * openssh-server
  * rsync
  * ssh
  * tcpdump
  * tmux
  * vim
  * wget

> [!TIP]
> You can disable the above "default packages" via the `--skip-default-pkgs`
> command line argument

Additionally, some packages are added based on the `--variant` and `--release`
arguments:

- For the `minbase` variant, if the release matches the following
  distributions, the corresponding packages are added:

    | **_Debian_**        | **_Kali_**          | **_Ubuntu_**          |
    | ------------------- | ------------------- | --------------------- |
    | dbus                | default-jdk         | linux-image-generic   |
    | gpg                 | linux-image-amd64   | linux-headers-generic |
    | initramfs-tools     | linux-headers-amd64 |                       |
    | linux-image-amd64   |                     |                       |
    | linux-headers-amd64 |                     |                       |
    | locales             |                     |                       |

- For the `mingui` variant, if the release matches the following
  distributions, the corresponding packages are added:

    | **_Debian_**   | **_Kali_**        | **_Ubuntu_**    |
    | -------------- | ----------------- | --------------- |
    | wmctrl         | kali-desktop-xfce | wmctrl          |
    | xdotool        | wmctrl            | xdotool         |
    | xfce4          | xdotool           | xubuntu-desktop |
    | xfce4-terminal |                   |                 |

---

## Makefile

A Makefile is included that has recipes for example vanilla images and other
common images. Run `make` by itself to see a list of targets and
short descriptions. For each target, the Makefile first checks if the image
already exists in the phenix database. If the image already exists, the
recipe will not continue. To fix this, first delete the existing image by
running `phenix image delete <target>`, then retry the `make <target>` command.
In addition to creating and building the phenix image, the Makefile also runs
`phenix image inject-miniexe ...` to automatically inject the `miniccc` binary
into the image after it has finished building. One additional helper target
included is `make clean` - after confirmation, this recipe will remove the
following files in the same directory as the Makefile:
`*.log *.qc2 *.tar *.vmdb`. More details on the image recipes available in
the Makefile are shown below.

> [!TIP]
> If building images behind a proxy, you may also need to edit and add the
> `scripts/atomic/proxy.sh` script to your build.

> [!CAUTION]
> If you change overlays and/or scripts on disk and rebuild an image with the
> same image config file, the changes will not be reflected in the newly built
> image. This is because the image is built from the config, not from the
> scripts/overlays on disk. Therefore, you have to update the config before you
> rebuild the image. To do so without having to re-run `phenix image create` and
> all of its command-line arguments just run `phenix image update name` where
> `name` is the name of your config. This command will update the config file
> with any changes made to the overlays and scripts on disk. Moreover, if they
> cannot be found on disk, no changes will be made to that overlay/script that
> cannot be found.

## Vanilla Linux Images

| **_Target_** | **_OS / Release_**  | **_Includes_** | **_Notes_** | **_GUI?_** |
| ------------ | ------------------- | -------------- | ----------- | ---------- |
| bookworm | Debian / bookworm | | | :white_check_mark: |
| kali | Kali / kali-rolling | `kali-tools-top10` | | :white_check_mark: |
| jammy | Ubuntu / jammy | | | :white_check_mark: |
| noble | Ubuntu / noble | | | :white_check_mark: |

## Experiment Linux Images

| **_Target_** | **_OS / Release_** | **_Includes_** | **_Notes_** | **_GUI?_** |
| ------------ | ------------------ | -------------- | ----------- | ---------- |
| bennu | Ubuntu / jammy | Bennu, Brash | Official SCEPTRE image used for running bennu in experiments (includes brash shell) | :x: |
| docker-hello-world | Ubuntu / noble | Docker | Shows how you can run a service (dockerd) inside the chroot image build environment | :x: |
| ntp | Ubuntu / noble | [chrony](https://chrony-project.org/doc/latest/chronyd.html) - network time protocol server | | :x: |
| vyos | VyOS / rolling | [VyOS](https://docs.vyos.io/en/latest/) | Open-source enterprise-grade router platform | :x: |
| minirouter | Ubuntu / noble | miniccc/minirouter | Minimega-based router | :x: |
| soaptools | Ubuntu / jammy | filebeat,zeek,msf | preconfigured image for the [soap-hil topology](https://github.com/sandialabs/sceptre-phenix-topologies/tree/main/soap-hil) | :white_check_mark:  |
| kali-harmonie | Kali / kali-rolling | Scapy, pybind11, HELICS, pyOpenDNP3, elasticsearch-py | Kali Linux image for the HARMONIE-SPS LDRD. | :white_check_mark: |
| kali-purple | Kali / kali-rolling | Kali Purple theme/menu, [Malcolm](https://github.com/idaholab/Malcolm) v26.12.0 (Arkime, Zeek, Suricata, OpenSearch Dashboards), Suricata (Emerging Threats Open rules, refreshed daily), Docker, [parseus](https://github.com/sandialabs/parseus) (Zeek Modbus/DNP3 integration on by default), [PEAT](https://github.com/sandialabs/PEAT) (GPL-3.0, `/usr/local/bin/peat`: the release binary on x86_64, the release wheel in a Python 3.13 venv on arm64) | Malcolm's web UI is on port 443 and parseus's on 8443 (HTTP 8080; set `PARSEUS_HTTPS_PORT`/`PARSEUS_HTTP_PORT` at build time or per experiment with the phēnix `nsm` app). parseus and Malcolm install on first boot, parseus first: from baked-in offline bundles with no network when built with `make kali-purple-bundle && make kali-purple OFFLINE=1` (the bundle step needs a host with a Docker daemon; parseus adds about 2 GB compressed and Malcolm about 7 GB; `PARSEUS_OFFLINE=1` or `MALCOLM_OFFLINE=1` alone bakes in just one; amd64 by default, `DOCKER_PLATFORM=linux/arm64` for an arm64 image), otherwise by building/pulling images (needs network, about 17 GB in all; retried with backoff until it succeeds). CI and the published image bake in parseus only. `PARSEUS_INTEGRATIONS=` builds it without Zeek; Suricata, Zeek and Malcolm's capture sniff the interface the phēnix `nsm` app picks, else the first interface with no IPv4 address; Malcolm's login is `admin` with a random password in `/root/malcolm-admin-password` unless the `nsm` app sets one; Malcolm's Zeek loads CISA's ICSNPP parsers (Modbus, DNP3, EtherNet/IP, BACnet, S7comm, OPC UA, ICCP/TASE.2, SLMP and more; on by default, the `nsm` app's `malcolm.ics` turns them off) and parseus's Zeek uses CISA's icsnpp-modbus from the parseus release that adds it; run `ics-parsers-check` on the VM to see what each Zeek loaded; give the VM 8+ cores and 32 GB RAM; PEAT is installed at build time; `make kali-purple` builds x86_64 (phenix's image builder targets amd64), and `scripts/kali-purple.sh` also runs in arm64 builds; 160G disk | :white_check_mark: |
| OT-Sim | Ubuntu / focal | OT-Sim, PandaPower, pyOpenDNP3, HELICS | Ubuntu image for OT-SIM and Panda Power projects | :x: |
| bennu-dev | Ubuntu / jammy | Bennu, Brash, VS Code, xrdp, Remmina, GNOME Web, Wireshark, Nmap | A modified version of the bennu image used for developing and troubleshooting bennu mid-experiment | :white_check_mark: |

## Contributing

This repository uses [prek](https://prek.j178.dev/) (a Rust drop-in alternative to `pre-commit`) to enforce repository-wide checks (shell linting, YAML linting, spell-checking, conventional commit messages, and general hygiene). The same checks run in CI via the [Lint workflow](.github/workflows/lint.yml).

Install the dev tooling and register the git pre-commit hooks once:

```bash
make install-dev
```

Run all hooks against every file manually:

```bash
make lint
# or, equivalently
prek run --all-files
```

See [CONTRIBUTING.md](.github/CONTRIBUTING.md) for additional contribution guidelines.
