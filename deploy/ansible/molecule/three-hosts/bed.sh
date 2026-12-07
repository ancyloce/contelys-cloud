#!/usr/bin/env bash
# Edge's three-host test bed (Edge's ticket 21), on the workstation that runs it:
#
#   bed.sh up            creates the bed, or brings it back to its configuration
#   bed.sh verify        checks it (verify.yml) and runs V14 (v14.yml); it leaves Valkey's primary on
#                        another host
#   bed.sh drain <host>  takes an Edge host out of the balancer and out of the internal name
#   bed.sh ready <host>  returns it to both
#   bed.sh down          removes the bed, its VMs, its network and its files
#
# The hosts are edge-1, edge-2 and edge-3. The bed keeps its files in $BED_STATE, by default
# ~/.cache/contelys-bed. Its network is the libvirt network contelys-bed, 10.20.0.0/24, whose gateway
# 10.20.0.1 runs the balancer, at port 443, and the DNS server. bed.sh up builds Edge's renderer at the
# version that the version manifest pins, from Edge's repository at $EDGE_REPO, by default the
# checkout's platform/edge, which needs that version's tag.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
ansible_dir=$(cd "$here/../.." && pwd)
network=contelys-bed
manifest=$(cd "$ansible_dir/../.." && pwd)/version-manifest.yaml
export EDGE_REPO=${EDGE_REPO:-$(cd "$ansible_dir/../.." && pwd)/platform/edge}
export BED_STATE=${BED_STATE:-$HOME/.cache/contelys-bed}
export LIBVIRT_DEFAULT_URI=qemu:///system
# Galaxy needs no credentials, and ansible-galaxy refuses a ~/.netrc that others may read.
export NETRC=/dev/null

molecule() {
  (cd "$ansible_dir" && command molecule "$1" --scenario-name three-hosts)
}

# The balancer's configuration, which converge writes and which names the hosts and the runtime API.
balancer=$BED_STATE/haproxy.cfg

# runtime sends one command to the balancer's runtime API, and gives up after 5 s.
runtime() {
  local port
  port=$(sed -n 's/^ *stats socket ipv4@127\.0\.0\.1:\([0-9]*\).*/\1/p' "$balancer")
  timeout 5 bash -c 'exec 3<>"/dev/tcp/127.0.0.1/$0" && printf "%s\n" "$1" >&3 && cat <&3' "$port" "$1"
}

# renderer builds Edge's renderer at the version that the manifest pins, once for each version.
renderer() {
  local version source
  version=$(awk '$1 == "edge:" {for (i = 2; i <= NF; i++) if ($i == "{version:") {sub(/,$/, "", $(i + 1)); print $(i + 1)}}' "$manifest")
  [ -x "$BED_STATE/edge-render-$version" ] && return
  source=$(mktemp -d)
  trap 'rm -rf "$source"' RETURN
  git -C "$EDGE_REPO" archive "$version" | tar -x -C "$source"
  (cd "$source" && GOWORK=off go build -buildvcs=false -o "$BED_STATE/edge-render-$version" ./cmd/edge)
}

# host_line names the line of the internal name's file that holds the host.
host_line() {
  printf '%s edge # %s' "$1" "$2"
}

# address_of prints a host's address, as the balancer's configuration names it.
address_of() {
  local address
  address=$(awk -v host="$1" '$1 == "server" && $2 == host {sub(/:.*/, "", $3); print $3}' "$balancer")
  if [ -z "$address" ]; then
    echo "unknown host '$1': edge-1, edge-2 or edge-3" >&2
    exit 2
  fi
  echo "$address"
}

case ${1:-} in
  up)
    mkdir -p "$BED_STATE"
    if ! virsh net-info "$network" > /dev/null 2>&1; then
      virsh net-define "$here/network.xml"
    fi
    if [ "$(virsh net-info "$network" | awk '/^Active:/ {print $2}')" != yes ]; then
      virsh net-start "$network"
    fi
    renderer
    molecule converge
    ;;
  verify)
    molecule verify
    ;;
  drain)
    address=$(address_of "${2:-}")
    hosts=$BED_STATE/dns/edge.hosts
    if [ ! -r "$hosts" ]; then
      echo "cannot read $hosts: run bed.sh up first" >&2
      exit 1
    fi
    # grep exits 1 when it keeps no line, and 2 when it cannot read the file.
    grep -v -F -x "$(host_line "$address" "$2")" "$hosts" > "$hosts.new" || [ $? -eq 1 ]
    mv "$hosts.new" "$hosts"
    runtime "set server edge/$2 state maint"
    ;;
  ready)
    address=$(address_of "${2:-}")
    hosts=$BED_STATE/dns/edge.hosts
    if ! grep -q -F -x "$(host_line "$address" "$2")" "$hosts"; then
      # The host lines stay in the order of the hosts, as converge writes them.
      { grep '^#' "$hosts"; { grep -v '^#' "$hosts"; host_line "$address" "$2"; echo; } | sort -t '#' -k 2; } > "$hosts.new"
      mv "$hosts.new" "$hosts"
    fi
    runtime "set server edge/$2 state ready"
    ;;
  down)
    molecule destroy
    if virsh net-info "$network" > /dev/null 2>&1; then
      virsh net-destroy "$network" > /dev/null 2>&1 || true
      virsh net-undefine "$network"
    fi
    rm -rf "$BED_STATE"
    ;;
  *)
    awk 'NR > 1 && !/^#/ {exit} NR > 1 {sub(/^# ?/, ""); print}' "$0"
    exit 2
    ;;
esac
