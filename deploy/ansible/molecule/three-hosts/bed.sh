#!/usr/bin/env bash
# Edge's three-host test bed (Edge's ticket 21), on the workstation that runs it:
#
#   bed.sh up            creates the bed, or brings it back to its configuration
#   bed.sh idempotence   converges again, and fails when that changes anything
#   bed.sh verify        checks it (verify.yml), Edge's role (edge.yml) and the balancer when an Edge
#                        instance fails (edge-failure.yml), and runs the scenarios; it leaves Valkey's
#                        primary on another host
#   bed.sh scenarios     runs the four scenarios that need more than one host, V08, V10, V14 and V21
#                        (scenarios.yml)
#   bed.sh causes        restarts Edge's instances for each cause of a restart, and checks the changes
#                        that restart none and an instance that does not become ready (edge-causes.yml)
#   bed.sh drain <host>  takes an Edge host out of the balancer and out of the internal name
#   bed.sh drain-observed <host>
#                        the same, after it appends to $BED_STATE/take-out-revisions the host and the
#                        revisions that its instance answers on five connections, 0.4 s apart
#                        (edge-causes.yml, Edge's ticket 33)
#   bed.sh drain-calling <address> <command>... <host>
#                        the same, after it starts <command> on the bed host at <address>, as root,
#                        whose output the caller reads with docker logs (v21.yml)
#   bed.sh ready <host>  returns it to both
#   bed.sh down          removes the bed, its VMs, its network and its files
#
# The hosts are edge-1, edge-2 and edge-3. The bed keeps its files in $BED_STATE, by default
# ~/.cache/contelys-bed. Its network is the libvirt network contelys-bed, 10.20.0.0/24, whose gateway
# 10.20.0.1 runs the balancer, at port 443, and the DNS server. bed.sh up builds Edge's renderer, which
# the role edge copies to each host in place of the tooling image's, at the version that the version
# manifest pins, from Edge's repository at $EDGE_REPO, by default the checkout's platform/edge, which
# needs that version's tag. With EDGE_SOURCE it builds the renderer of that working tree of Edge
# instead, at every bed.sh up, which renders for the image that the manifest pins.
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

# The renderer that the role edge copies to the hosts, whose path molecule.yml reads.
edge_version=$(awk '$1 == "edge:" {for (i = 2; i <= NF; i++) if ($i == "{version:") {sub(/,$/, "", $(i + 1)); print $(i + 1)}}' "$manifest")
if [ -n "${EDGE_SOURCE:-}" ]; then
  export BED_EDGE_RENDERER=$BED_STATE/edge-render-source
else
  export BED_EDGE_RENDERER=$BED_STATE/edge-render-$edge_version
fi

# renderer builds Edge's renderer: that of EDGE_SOURCE at every call, or that of the version that the
# manifest pins, once for each version.
renderer() {
  local source
  if [ -n "${EDGE_SOURCE:-}" ]; then
    build_renderer "$EDGE_SOURCE" "$BED_EDGE_RENDERER"
    return
  fi
  [ -x "$BED_EDGE_RENDERER" ] && return
  source=$(mktemp -d)
  trap 'rm -rf "$source"' RETURN
  edge_tree "$source"
  build_renderer "$source" "$BED_EDGE_RENDERER"
}

# edge_tree writes into the directory $1 the source tree of Edge whose renderer the bed runs: the
# working tree EDGE_SOURCE, or the version that the manifest pins.
edge_tree() {
  if [ -n "${EDGE_SOURCE:-}" ]; then
    cp -R "$EDGE_SOURCE/." "$1"
  else
    git -C "$EDGE_REPO" archive "$edge_version" | tar -x -C "$1"
  fi
}

# build_renderer builds the renderer of Edge's source tree at $1 as $2.
build_renderer() {
  (cd "$1" && GOWORK=off go build -buildvcs=false -o "$2" ./cmd/edge)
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
  idempotence)
    molecule idempotence
    ;;
  verify)
    molecule verify
    ;;
  scenarios)
    BED_VERIFY=scenarios.yml molecule verify
    ;;
  causes)
    # The renderer of the next version, whose config.yaml differs from this one's in one value, as a new
    # version of Edge's defaults would.
    renderer
    next=$(mktemp -d)
    trap 'rm -rf "$next"' EXIT
    edge_tree "$next"
    sed -i 's/^  worker_rlimit_nofile: 20480$/  worker_rlimit_nofile: 20481/' "$next/internal/infrastructure/defaults.yaml"
    grep -q '^  worker_rlimit_nofile: 20481$' "$next/internal/infrastructure/defaults.yaml"
    build_renderer "$next" "$BED_STATE/edge-render-next"
    BED_NEXT_RENDERER=$BED_STATE/edge-render-next BED_VERIFY=edge-causes.yml molecule verify
    ;;
  drain-calling)
    shift
    caller=$1
    shift
    host=${*: -1}
    command=$(printf '%q ' "${@:1:$#-1}")
    ssh -i "$BED_STATE/ssh/id_ed25519" -o BatchMode=yes -o IdentitiesOnly=yes -o LogLevel=ERROR \
      -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "contelys@$caller" "sudo $command" > /dev/null
    exec "$0" drain "$host"
    ;;
  drain-observed)
    address=$(address_of "${2:-}")
    # From the host itself, whose loopback address reaches the instance's internal listener, as
    # create.yml's user and key connect. Each read opens a connection of its own, which any worker
    # process may take, and the line lists every revision that they answered. The answer carries
    # only the revision and a digest, so the instance's certificate needs no check here.
    revisions=$(ssh -i "$BED_STATE/ssh/id_ed25519" -o BatchMode=yes -o IdentitiesOnly=yes -o LogLevel=ERROR \
      -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "contelys@$address" \
      'set -e; for read in 1 2 3 4 5; do curl --silent --show-error --fail --insecure --max-time 5 --resolve edge:9444:127.0.0.1 https://edge:9444/edge/revision; echo; sleep 0.4; done' \
      | sed -n 's/.*"revision":"\([^"]*\)".*/\1/p' | sort -u | paste -s -d , -)
    if [ -z "$revisions" ]; then
      echo "the instance on $2 answered no revision" >&2
      exit 1
    fi
    echo "$2 $revisions" >> "$BED_STATE/take-out-revisions"
    exec "$0" drain "$2"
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
