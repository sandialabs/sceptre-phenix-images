.PHONY: help check_clean bookworm kali kali-harmonie kali-purple kali-purple-bundle parseus-bundle malcolm-bundle jammy noble bennu minirouter _minirouter_img docker-hello-world ntp vyos ubuntu-soaptools clean ot-sim lint install-dev update-actions

.ONESHELL: # for heredoc and exit

comma := ,
empty :=
space := $(empty) $(empty)

# this addresses case of /phenix differing between host and container
WORKDIR ?= $(CURDIR)

PHENIX=docker exec -t phenix phenix
PHENIX_IMAGE_BUILD=$(PHENIX) image build -o $(WORKDIR) -c -x $(@) || exit 1
CHECK_IMAGE=if $(PHENIX) cfg list | grep Image | awk '{print $$6}' | grep "^$(@)$$" >/dev/null; then echo "\n\tphenix image already exists: '$(@)' -- run 'phenix image delete $(@)' first\n"; exit 1; fi
CHECK_TAR=if [ -f $(@).tar ]; then echo -n "Image rootfs tar archive already exists: '$(@).tar'. Are you sure you want to use it (no updates to release or packages)? [y/N] " && read ans && if [ $${ans:-N} != y ]; then exit 1; fi; fi
MINICCC=`if [ -f /phenix/miniccc ]; then echo /phenix/miniccc; else echo $(WORKDIR)/miniccc; fi`
INJECT_MINICCC=if test -f $(WORKDIR)/$(@).qc2; then $(PHENIX) image inject-miniexe $(MINICCC) $(WORKDIR)/$(@).qc2; echo "----- Injected miniccc into $(@).qc2 -----"; fi
# To disable compression, change below to 'COMPRESS='
COMPRESS=--compress
# Use different Ubuntu mirror, for example 'UBUNTU_MIRROR=--mirror="https://mirror.example.com/ubuntu/ubuntu"'
UBUNTU_MIRROR=
# Use a specific Kali mirror instead of the http.kali.org redirector (kali, kali-harmonie, kali-purple),
# for example 'KALI_MIRROR=--mirror=http://mirrors.ocf.berkeley.edu/kali'
KALI_MIRROR=
# tmp dir with plenty of space to use for vyos miniccc injection
# override with env var if needed
VYOSTMP?=$(WORKDIR)/vyostmp/
# Default directory for bennu source code to be located.
BENNU_DIR=

# Show this help
help:
	@cat $(MAKEFILE_LIST) | docker run --rm -i xanders/make-help

check_clean:
	@echo -n "Are you sure you want to delete [*.log *.qc2 *.tar *.vmdb]? [y/N] " && read ans && [ $${ans:-N} = y ]

##
## --------------------------------------- Vanilla image builds ---------------------------------------
##

# Build bookworm.qc2	-- Debian Bookworm, GUI
bookworm:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -r bookworm -v mingui $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Build kali.qc2		-- Kali, GUI
kali:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -P kali-tools-top10 -r kali-rolling -v mingui -s 80G $(KALI_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Build kali-harmonie.qc2	-- Kali for HARMONIE-SPS LDRD, GUI
kali-harmonie:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -l main,non-free,contrib -r kali-rolling -v minbase -s 50G $(KALI_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Build kali-purple.qc2	-- Kali Purple + Malcolm (Arkime, Zeek, Suricata, OpenSearch) + parseus (Zeek DPI) + Suricata (ET Open) + PEAT, GUI
# Malcolm's web UI is on 443 and parseus's on PARSEUS_HTTPS_PORT (default 8443; PARSEUS_HTTP_PORT 8080).
# The VM wants 8+ cores and 32 GB of RAM. Both stacks install on first boot. By default they fetch their
# container images then (about 2 GB for parseus, 15 GB for Malcolm). To bake them in so first boot needs
# no network, stage them first on a docker host with 'make kali-purple-bundle' (or parseus-bundle /
# malcolm-bundle) and build with PARSEUS_OFFLINE=1 and/or MALCOLM_OFFLINE=1 (OFFLINE=1 sets both).
# The Malcolm bundle adds about 7 GB to the image; CI bakes in only parseus's.
# PARSEUS_REPO / PARSEUS_REF / PARSEUS_INTEGRATIONS / PARSEUS_HTTP_PORT / PARSEUS_HTTPS_PORT (make vars or
# env) are baked, shell-quoted, into a generated copy of the script, since docker exec does not carry them
# into the chroot build. PARSEUS_INTEGRATIONS defaults to zeek; 'make kali-purple PARSEUS_INTEGRATIONS='
# leaves Zeek off. The Malcolm release is pinned in scripts/malcolm.sh.
PARSEUS_INTEGRATIONS ?= zeek
PARSEUS_HTTP_PORT ?= 8080
PARSEUS_HTTPS_PORT ?= 8443
PARSEUS_OFFLINE ?= $(OFFLINE)
MALCOLM_OFFLINE ?= $(OFFLINE)
export PARSEUS_REPO PARSEUS_REF PARSEUS_INTEGRATIONS PARSEUS_HTTP_PORT PARSEUS_HTTPS_PORT
KALI_PURPLE_SCRIPT=$(WORKDIR)/scripts/kali-purple.configured.sh
KALI_PURPLE_OVERLAYS=$(subst $(space),$(comma),$(strip $(if $(PARSEUS_OFFLINE),$(WORKDIR)/overlays/parseus-bundle) $(if $(MALCOLM_OFFLINE),$(WORKDIR)/overlays/malcolm-bundle)))
kali-purple:
	@if [ -n "$(PARSEUS_OFFLINE)" ] && [ ! -d "$(CURDIR)/overlays/parseus-bundle/opt/parseus-bundle" ]; then echo "\n\tPARSEUS_OFFLINE set but no bundle: run 'make parseus-bundle' first\n"; exit 1; fi
	@if [ -n "$(MALCOLM_OFFLINE)" ] && [ ! -d "$(CURDIR)/overlays/malcolm-bundle/opt/malcolm-bundle" ]; then echo "\n\tMALCOLM_OFFLINE set but no bundle: run 'make malcolm-bundle' first\n"; exit 1; fi
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@python3 -I -c 'import os,shlex,sys; sys.stdout.write("#!/bin/sh\n" + "".join("%s=%s\n" % (k, shlex.quote(os.environ.get(k, ""))) for k in ("PARSEUS_REPO","PARSEUS_REF","PARSEUS_INTEGRATIONS","PARSEUS_HTTP_PORT","PARSEUS_HTTPS_PORT")) + open(sys.argv[1]).read().split("\n", 1)[1])' $(WORKDIR)/scripts/kali-purple.sh > $(KALI_PURPLE_SCRIPT)
	@$(PHENIX) image create -P kali-linux-headless $(if $(KALI_PURPLE_OVERLAYS),-O $(KALI_PURPLE_OVERLAYS)) -T $(WORKDIR)/scripts/atomic/nsm.sh,$(WORKDIR)/scripts/malcolm.sh,$(KALI_PURPLE_SCRIPT) -r kali-rolling -v mingui -s 160G $(KALI_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Stage both offline bundles for kali-purple; needs docker, git, make, python3 >= 3.11 and about 25 GB free
kali-purple-bundle: parseus-bundle malcolm-bundle

# Stage the parseus offline bundle (~2 GB of container images, amd64 unless DOCKER_PLATFORM=linux/arm64) into overlays/parseus-bundle
parseus-bundle:
	@$(CURDIR)/scripts/parseus-bundle.sh $(CURDIR)/overlays/parseus-bundle

# Stage the Malcolm offline bundle (source plus ~7 GB of container images, amd64 unless DOCKER_PLATFORM=linux/arm64) into overlays/malcolm-bundle
malcolm-bundle:
	@$(CURDIR)/scripts/malcolm-bundle.sh $(CURDIR)/overlays/malcolm-bundle

# Build jammy.qc2		-- Ubuntu Jammy, GUI
jammy:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -r jammy -v mingui $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Build noble.qc2		-- Ubuntu Noble, GUI
noble:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -r noble -v mingui $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

##
## ------------------------------------- Experiment image builds --------------------------------------
##

# Build bennu.qc2			-- Ubuntu Jammy, bennu, brash
bennu:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -r jammy -O $(WORKDIR)/overlays/bennu,$(WORKDIR)/overlays/brash -T $(WORKDIR)/scripts/bennu.sh $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Build docker-hello-world.qc2	-- Ubuntu Noble, Docker hello-world
docker-hello-world:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -T $(WORKDIR)/scripts/atomic/docker.sh $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)

# Build ot-sim.qc2          -- Ubuntu Focal, OTSim, Pandas, 
ot-sim:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -r focal -T $(WORKDIR)/scripts/ot-sim.sh $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Build ntp.qc2			-- Ubuntu Noble, chrony
ntp:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -P chrony $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Build vyos.qc2			-- VyOS rolling
vyos:
	@set -e
	@cd $(WORKDIR)/scripts/vyos/
	@VYOSTMP=$(VYOSTMP) ./build-vyos.sh -m $(MINICCC)
	@if command -v virt-sparsify >/dev/null 2>&1; then \
		echo "virt-sparsify found — creating sparse copy to $(WORKDIR)/vyos.qc2"; \
		virt-sparsify vyos.qc2 $(WORKDIR)/vyos.qc2 && rm -f vyos.qc2 || { echo "virt-sparsify failed — falling back to move"; mv vyos.qc2 $(WORKDIR); }; \
	else \
		echo "virt-sparsify not found — not sparsifying, moving vyos.qc2"; \
		mv vyos.qc2 $(WORKDIR); \
	fi

# Build minirouter.qc2 		-- Ubuntu Noble, minirouter
minirouter: _minirouter_img

_minirouter_img: # use _img to avoid conflict with minirouter binary
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create --scripts $(WORKDIR)/scripts/minirouter.sh -O $(WORKDIR)/overlays/minirouter -P dnsmasq,openvswitch-switch,bird,nano,iptables,nftables,isc-dhcp-client,isc-dhcp-common -r noble $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)
	if test -f $(WORKDIR)/$(@).qc2; then $(PHENIX) image inject-miniexe $(WORKDIR)/minirouter $(WORKDIR)/$(@).qc2; echo "----- Injected minirouter into $(@).qc2 -----"; fi
	@mv -f $(WORKDIR)/$(@).qc2 $(WORKDIR)/minirouter.qc2

# Build ubuntu-soaptools.qc2	-- Ubuntu Jammy, soaptools
ubuntu-soaptools:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create -r jammy -v mingui -s 50G -T $(WORKDIR)/scripts/atomic/ubuntu-user.sh,$(WORKDIR)/scripts/soaptools.sh $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

# Build bennu-dev.qc2			-- Ubuntu Jammy, bennu-dev, bennu, brash, GUI
bennu-dev:
	@$(CHECK_IMAGE)
	@$(CHECK_TAR)
	@$(PHENIX) image create --size 32G -r jammy -v mingui -O $(WORKDIR)/overlays/bennu-dev,$(WORKDIR)/overlays/bennu,$(WORKDIR)/overlays/brash -T $(WORKDIR)/scripts/bennu-dev.sh $(BENNU_DIR) $(UBUNTU_MIRROR) $(COMPRESS) $(@)
	@$(PHENIX_IMAGE_BUILD)
	@$(INJECT_MINICCC)

##
## ------------------------------------------ Administration ------------------------------------------
##

# Delete files [*.log *.qc2 *.tar *.vmdb]
clean: check_clean
	@echo "Deleting *.log *.qc2 *.tar *.vmdb..."
	rm -f *.log *.qc2 *.tar *.vmdb

##
## ------------------------------------------ Linting ------------------------------------------
##

# Run all prek hooks across the whole repository
lint:
	@command -v prek > /dev/null || { echo "Error: 'prek' not found. Run 'make install-dev' first."; exit 1; }
	@prek run --all-files

# Install local dev tooling (prek) and register git pre-commit hooks
install-dev:
	@command -v prek > /dev/null || pip install 'prek>=0.4.3'
	@prek install

update-actions:
	@echo "Updating pinned actions in GitHub workflows..."
	@docker run --rm -v $(CURDIR):/workflows mheap/pin-github-action .github/workflows/
