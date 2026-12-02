#!/bin/sh
# The commands of the tooling image (ADR 0058): those of the single-VM evaluation profile, and realm,
# which applies Identity's application realm.
#
#   tooling compose <dir>     writes the Compose project into <dir>, with the images that the version
#                             manifest pins; docker compose up then starts it. It needs the Docker
#                             socket mounted, to learn the group that may use it
#   tooling render            creates the certificate authority at the first start, issues Edge's
#                             certificates and renders Edge's configuration into /state
#   tooling confirm           confirms that the running Edge applied the rendered revision, through
#                             its internal and control listeners on the host's loopback address
#   tooling apply             renders, then confirms: a route change
#   tooling certificate <name>  issues a certificate for the workload <name> from the authority
#   tooling identity          writes what Identity's instance of the profile reads into /identity: its
#                             certificate from the authority, its two signing keys and the secrets of
#                             its two clients at Keycloak, which it creates once, the access files of
#                             the set and its configuration. What the profile's other services decide
#                             comes from the environment: the addresses at which Identity reaches its
#                             database, Kafka, Keycloak and Edge's internal listener, and the file
#                             that holds the password of its database role. It runs as root, after
#                             the first rendering
#   tooling realm <file>...   applies Identity's application realm to Keycloak with the play of the set
#                             (Identity ADR 0001), giving it the variables of each file, in JSON or
#                             YAML, which the head of the play lists. SSL_CERT_FILE names the
#                             certificate authority against which the play verifies Keycloak, and the
#                             play trusts no other (ADR 0039). It runs as any user, and a second run
#                             changes nothing
#
# identity runs as root, because it reads the authority's key and hands its files to Identity's user.
# render, confirm and certificate run as the user apisix (uid 636), so that Edge can read what they
# write. render also needs the Docker socket, the host's network and EDGE_IMAGE, the pinned image of
# Edge, because its trial load starts a throwaway Edge through the Docker engine (Edge ADR 0004), and
# confirm needs the host's network (Edge ADR 0005).
set -eu

SET=/opt/contelys
STATE=/state
CA=$STATE/ca
# The authority lives on the evaluation host (ADR 0039), and a certificate it issues lives 90 days and
# is issued again when 30 remain.
CA_DAYS=1825
DAYS=90
RENEW_SECONDS=2592000

# What Identity's instance reads: the directory that it mounts at /etc/identity, and the user of its
# image.
IDENTITY=/identity
IDENTITY_USER=65532

fail() {
  echo "tooling: $*" >&2
  exit 1
}

# digest prints the image digest that the version manifest pins for the deployable $1, quoted as the
# layout standard writes it or plain.
digest() {
  sed -n "s/^  $1: {version: [^,]*, digest: \"\{0,1\}\([^,}\"]*\)\"\{0,1\}[,}].*$/\1/p" "$SET/version-manifest.yaml"
}

# gateway prints the address of the default route, which is the Docker host on the default bridge:
# the address that host-gateway names, where the profile's containers reach each other.
gateway() {
  hex=$(awk '$2 == "00000000" { print $3; exit }' /proc/net/route)
  [ -n "$hex" ] || fail "this container has no default route"
  printf '%d.%d.%d.%d\n' "0x${hex#??????}" "0x$(echo "$hex" | cut -c5-6)" "0x$(echo "$hex" | cut -c3-4)" "0x$(echo "$hex" | cut -c1-2)"
}

compose() {
  out=$1
  [ -d "$out" ] || fail "compose: $out is not a directory"
  [ -S /var/run/docker.sock ] || fail "compose: mount the Docker socket with -v /var/run/docker.sock:/var/run/docker.sock:ro, so that the group that may use it is known"
  edge=$(digest edge)
  case $edge in
    sha256:*) ;;
    *) fail "compose: the version manifest pins no image of edge" ;;
  esac
  # Identity's image, once the manifest pins one. Its services stay behind the Compose profile
  # identity until what Identity depends on is in the profile.
  identity=$(digest identity)
  cp "$SET/compose/compose.yaml" "$SET/compose/instances.yaml" "$out/"
  # The installation file is the evaluator's: it is written once and never replaced.
  [ -e "$out/installation.yaml" ] || cp "$SET/compose/installation.yaml" "$out/"
  {
    echo "TOOLING_IMAGE=$TOOLING_IMAGE"
    echo "EDGE_IMAGE=$REGISTRY/edge@$edge"
    case $identity in
      sha256:*) echo "IDENTITY_IMAGE=$REGISTRY/identity@$identity" ;;
    esac
    echo "HOST_GATEWAY=$(gateway)"
    echo "DOCKER_GID=$(stat -c %g /var/run/docker.sock)"
  } > "$out/.env"
  # Compose checks every bind source when it creates the containers, before render has run, so the
  # files that render later renames into place exist from the start.
  mkdir -p "$out/state/rendered/edge" "$out/state/secrets"
  touch "$out/state/rendered/config.yaml" "$out/state/secrets/ca.crt"
  chown -R 636:636 "$out/state"
  chmod 700 "$out/state"
  echo "Wrote the Compose project to $out. Start it there with: docker compose up -d"
}

authority() {
  [ -f "$CA/ca.key" ] && return
  mkdir -p "$CA"
  openssl req -x509 -new -noenc -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
    -keyout "$CA/ca.key" -out "$CA/ca.crt" -days "$CA_DAYS" -subj "/CN=Contelys evaluation authority" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null
  chmod 600 "$CA/ca.key"
}

# issue <directory> <file name> <DNS name>... issues a certificate for the names, unless the one in
# place is the authority's and still has more than 30 days to run.
issue() {
  dir=$1
  name=$2
  shift 2
  if [ -f "$dir/$name.crt" ] && openssl x509 -in "$dir/$name.crt" -noout -checkend "$RENEW_SECONDS" >/dev/null &&
    openssl verify -CAfile "$CA/ca.crt" "$dir/$name.crt" >/dev/null 2>&1; then
    return
  fi
  names=""
  for dns in "$@"; do
    names="${names:+$names,}DNS:$dns"
  done
  mkdir -p "$dir"
  openssl req -x509 -new -noenc -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
    -CA "$CA/ca.crt" -CAkey "$CA/ca.key" -keyout "$dir/$name.key.new" -out "$dir/$name.crt.new" \
    -days "$DAYS" -subj "/CN=$1" -addext "subjectAltName=$names" -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=serverAuth,clientAuth" 2>/dev/null
  chmod 600 "$dir/$name.key.new"
  mv "$dir/$name.key.new" "$dir/$name.key"
  mv "$dir/$name.crt.new" "$dir/$name.crt"
}

# setting <key> prints a value of the installation file, which holds one "key: value" per line.
setting() {
  sed -n "s/^$1: *\([^ #]*\).*$/\1/p" /etc/contelys/installation.yaml
}

# hostnames <command> reads the two hostnames of the installation file into application and
# authentication.
hostnames() {
  application=$(setting application_hostname)
  authentication=$(setting authentication_hostname)
  [ -n "$application" ] && [ -n "$authentication" ] || fail "$1: the installation file names no hostnames"
}

render() {
  [ -n "${EDGE_IMAGE:-}" ] || fail "render: EDGE_IMAGE names no image of edge"
  authority
  hostnames render
  # Each public hostname has its own certificate, which names it alone (Edge detailed design,
  # section 03).
  issue "$STATE/secrets" application "$application"
  issue "$STATE/secrets" authentication "$authentication"
  # Edge's own certificate, for the name edge, serves its internal listener.
  issue "$STATE/secrets" edge edge
  cp "$CA/ca.crt" "$STATE/secrets/ca.crt"
  edge render --instances /etc/contelys/instances.yaml --installation /etc/contelys/installation.yaml \
    --fragments "$SET/fragments" --contracts "$SET/contracts" --secrets "$STATE/secrets" --revision "$COMMIT" \
    --image "$EDGE_IMAGE" --out "$STATE/rendered"
}

# confirm reads the fixed-response route of the profile's one Edge instance, named edge in the
# instances file, and the ids that its control listener reports (Edge detailed design, section 03).
confirm() {
  edge confirm --out "$STATE/rendered" --instance edge --revision "$COMMIT" \
    --internal 127.0.0.1:9444 --control 127.0.0.1:9090 --secrets "$STATE/secrets"
}

certificate() {
  authority
  issue "$STATE/certs" "$1" "$1"
  cp "$CA/ca.crt" "$STATE/certs/ca.crt"
}

# once <file> <command>... writes what the command prints into the file, unless the file holds
# something: a key or a secret that the profile creates for a deployable stays the same from then on.
once() {
  file=$1
  shift
  [ -s "$file" ] && return
  "$@" > "$file.new"
  mv "$file.new" "$file"
}

identity() {
  [ -d "$IDENTITY" ] || fail "identity: mount the directory that Identity's instance reads at $IDENTITY"
  [ -n "${IDENTITY_DATABASE_URL:-}" ] && [ -n "${IDENTITY_KAFKA_BROKERS:-}" ] && [ -n "${IDENTITY_KEYCLOAK_URL:-}" ] && [ -n "${IDENTITY_EDGE_URL:-}" ] ||
    fail "identity: IDENTITY_DATABASE_URL, IDENTITY_KAFKA_BROKERS, IDENTITY_KEYCLOAK_URL and IDENTITY_EDGE_URL name what Identity reaches, which the profile does not hold yet"
  [ -s "${IDENTITY_DATABASE_PASSWORD_FILE:-}" ] ||
    fail "identity: IDENTITY_DATABASE_PASSWORD_FILE names the file that holds the password of Identity's database role"
  [ -f "$CA/ca.key" ] || fail "identity: the profile has no certificate authority yet, which the first rendering creates"
  hostnames identity
  # No other user of the host reads anything here, at any moment of the writing.
  umask 077
  chown "$IDENTITY_USER:$IDENTITY_USER" "$IDENTITY"
  chmod 700 "$IDENTITY"

  # Identity's certificate, for the name identity, and the authority that it trusts (ADR 0039).
  issue "$IDENTITY/tls" identity identity
  cp "$CA/ca.crt" "$IDENTITY/tls/ca.crt"
  # The keys that sign internal and workload tokens, one of each kind (ADR 0052), and the secrets of
  # the realm's clients identity and identity-admin. The evaluation profile creates them once, here.
  # The two client secrets have a directory of their own, because the realm's play reads them too.
  mkdir -p "$IDENTITY/secrets/keycloak"
  once "$IDENTITY/secrets/internal-signing-key.pem" openssl genpkey -algorithm ed25519
  once "$IDENTITY/secrets/workload-signing-key.pem" openssl genpkey -algorithm ed25519
  once "$IDENTITY/secrets/keycloak/client-secret" openssl rand -hex 32
  once "$IDENTITY/secrets/keycloak/admin-client-secret" openssl rand -hex 32
  # The password of Identity's database role, which the database's side creates.
  cp "$IDENTITY_DATABASE_PASSWORD_FILE" "$IDENTITY/secrets/database-password.new"
  mv "$IDENTITY/secrets/database-password.new" "$IDENTITY/secrets/database-password"
  # The access files of the set, which Identity reads as configuration (ADR 0058).
  rm -rf "$IDENTITY/access.new"
  mkdir "$IDENTITY/access.new"
  cp "$SET"/access/*.yaml "$IDENTITY/access.new/"
  rm -rf "$IDENTITY/access"
  mv "$IDENTITY/access.new" "$IDENTITY/access"
  # The configuration, at the revision of the set. No deployable of the profile requests workload
  # tokens with a secret yet, so no digest is listed.
  cat > "$IDENTITY/config.yaml.new" <<CONFIG
revision: $COMMIT
listen: ":8443"
tls:
  certificate: /etc/identity/tls/identity.crt
  key: /etc/identity/tls/identity.key
  authority: /etc/identity/tls/ca.crt
database:
  url: "$IDENTITY_DATABASE_URL"
  password_file: /etc/identity/secrets/database-password
signing_keys:
  internal: /etc/identity/secrets/internal-signing-key.pem
  workload: /etc/identity/secrets/workload-signing-key.pem
application_origin: https://$application
keycloak:
  public_url: https://$authentication
  internal_url: "$IDENTITY_KEYCLOAK_URL"
  realm: contelys
  client_id: identity
  client_secret_file: /etc/identity/secrets/keycloak/client-secret
  admin_client_id: identity-admin
  admin_client_secret_file: /etc/identity/secrets/keycloak/admin-client-secret
kafka:
  brokers: ["$IDENTITY_KAFKA_BROKERS"]
edge:
  internal_url: "$IDENTITY_EDGE_URL"
access_files: /etc/identity/access
secret_digests: {}
CONFIG
  mv "$IDENTITY/config.yaml.new" "$IDENTITY/config.yaml"
  chown -R "$IDENTITY_USER:$IDENTITY_USER" "$IDENTITY"
  chmod -R go-rwx "$IDENTITY"
}

realm() {
  [ -n "${SSL_CERT_FILE:-}" ] && [ -f "$SSL_CERT_FILE" ] && [ -r "$SSL_CERT_FILE" ] ||
    fail "realm: SSL_CERT_FILE names no certificate authority to verify Keycloak against"
  # Each file becomes a pair "-e @file" of the play's arguments.
  count=$#
  while [ "$count" -gt 0 ]; do
    [ -f "$1" ] && [ -r "$1" ] || fail "realm: $1 is not a file of variables that can be read"
    set -- "$@" -e "@$1"
    shift
    count=$((count - 1))
  done
  # Ansible runs as the scenarios' image runs it: its home is writable for whichever user runs it. The
  # play trusts the named authority alone, so the directory of further authorities is an empty one in
  # place of the image's public ones (ADR 0039), and it runs without verbosity, which would print the
  # variables of a task, the SMTP password among them.
  HOME=/tmp ANSIBLE_HOME=/tmp/.ansible ANSIBLE_LOCAL_TEMP=/tmp/.ansible ANSIBLE_PYTHON_INTERPRETER=auto_silent \
    ANSIBLE_VERBOSITY=0 SSL_CERT_DIR="$SET/no-authorities" \
    ansible-playbook -i localhost, "$SET/realm/realm.yaml" "$@"
}

case "${1:-}" in
  compose) [ $# -eq 2 ] || fail "usage: tooling compose <dir>"; compose "$2" ;;
  render) [ $# -eq 1 ] || fail "usage: tooling render"; render ;;
  confirm) [ $# -eq 1 ] || fail "usage: tooling confirm"; confirm ;;
  # Not render && confirm: within an AND-OR list sh ignores set -e, also in the functions it calls.
  apply) [ $# -eq 1 ] || fail "usage: tooling apply"; render; confirm ;;
  certificate) [ $# -eq 2 ] || fail "usage: tooling certificate <name>"; certificate "$2" ;;
  identity) [ $# -eq 1 ] || fail "usage: tooling identity"; identity ;;
  realm) [ $# -ge 2 ] || fail "usage: tooling realm <file of variables>..."; shift; realm "$@" ;;
  *) fail "usage: tooling compose <dir> | render | confirm | apply | certificate <name> | identity | realm <file>..." ;;
esac
