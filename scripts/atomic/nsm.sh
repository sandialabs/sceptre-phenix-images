#!/bin/sh
##############################################################################
# INSTALLS:
#   [ nsm-capture-iface ]
#     - Prints the interface that network security monitoring (Suricata, Zeek,
#       Malcolm) sniffs, and brings it up. Used by the kali-purple image.
##############################################################################
# The phenix nsm app (sceptre-phenix-apps) picks the interface per experiment: it injects
# /etc/phenix/nsm.env with NSM_CAPTURE_INDEX, the interface's 1-based position in the node's
# topology. phenix's startup script (3_interfaces-start.sh) numbers the guest's links the same way
# (the Nth non-loopback link of `ip -oneline -4 link show`), so the index names the same NIC.
# Without it: the first link with no IPv4 address (a mirror port), else the default route's link.
set -ex

mkdir -p /etc/phenix
cat > /usr/local/sbin/nsm-capture-iface <<'EOF'
#!/bin/sh
set -eu
NSM_ENV=/etc/phenix/nsm.env

idx=$(sed -n 's/^NSM_CAPTURE_INDEX=//p' "$NSM_ENV" 2>/dev/null | tail -n 1)
case "$idx" in
  "") ;;
  [1-9]|[1-9][0-9]|[1-9][0-9][0-9]) ;;
  *) echo "nsm-capture-iface: bad NSM_CAPTURE_INDEX '$idx' in $NSM_ENV" >&2; exit 2 ;;
esac

if [ -n "$idx" ]; then
  dev=$(ip -oneline -4 link show | grep -iv 'LOOPBACK' | awk -v n="$idx" 'NR==n {split($2, d, ":"); print d[1]}')
  if [ -z "$dev" ]; then
    echo "nsm-capture-iface: NSM_CAPTURE_INDEX=$idx, but the guest has fewer interfaces" >&2
    exit 1
  fi
else
  dev=""
  for d in $(ip -oneline link show | grep -iv 'LOOPBACK' | awk '{split($2, x, ":"); split(x[1], y, "@"); print y[1]}'); do
    case "$d" in docker*|br-*|veth*|virbr*|tun*|tap*|gre*|erspan*|wg*) continue ;; esac
    if [ -z "$(ip -oneline -4 addr show dev "$d")" ]; then
      dev=$d
      break
    fi
  done
  if [ -z "$dev" ]; then
    dev=$(ip -oneline route show default | awk '{for (i = 1; i < NF; i++) if ($i == "dev") {print $(i + 1); exit}}')
  fi
  if [ -z "$dev" ]; then
    echo "nsm-capture-iface: no interface to capture on" >&2
    exit 1
  fi
fi

ip link set dev "$dev" up
echo "$dev"
EOF
chmod 0755 /usr/local/sbin/nsm-capture-iface
