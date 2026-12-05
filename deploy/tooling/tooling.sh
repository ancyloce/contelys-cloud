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
#   tooling postgres <role>...  writes what the profile's PostgreSQL reads into /postgres: its
#                             certificate, its client authentication, which takes TLS alone, the
#                             password of its superuser and one password for each role, each created
#                             once. Each role gets a database of its own (ADR 0036). It runs as root,
#                             after the first rendering
#   tooling keycloak          writes what the profile's Keycloak reads into /keycloak: its certificate,
#                             its options, the password of its first administrator, which it creates
#                             once, the copy of its database role's password, the theme and the list
#                             of passwords of the realm, and the variables with which the realm's play
#                             applies the application realm. The mail server is the profile's Mailpit,
#                             unless the project holds smtp.yaml, the evaluator's own SMTP setting in
#                             the play's form. It runs as root, after the first rendering
#   tooling mailpit           writes the certificate of the profile's Mailpit into /mailpit
#   tooling valkey            writes what the profile's Valkey reads into /valkey: its certificate for
#                             the name valkey and its users, of which Edge's alone is on, with the
#                             password that the first rendering created. It runs as root, after the
#                             first rendering
#   tooling identity          writes what Identity's instance of the profile reads into /identity: its
#                             certificate from the authority, its two signing keys and the secrets of
#                             its two clients at Keycloak, which it creates once, the access files of
#                             the deployables that the manifest pins and its configuration. What the
#                             profile's other services decide comes from the environment: the
#                             addresses at which Identity reaches its database, Kafka, Keycloak and
#                             Edge's internal listener, and the file that holds the password of its
#                             database role. It runs as root, after the first rendering
#   tooling notifications     writes what Notifications' instance of the profile reads into
#                             /notifications: its certificate from the authority, its workload secret,
#                             which tooling identity creates, the copy of its database role's password,
#                             the evaluator's SMTP setting, with its password, and its configuration. It
#                             warns of an SMTP setting without TLS. What the profile's other services
#                             decide comes from the environment, as for identity. It runs as root, after
#                             tooling identity
#   tooling realm <file>...   applies Identity's application realm to Keycloak with the play of the set
#                             (Identity ADR 0001), giving it the variables of each file, in JSON or
#                             YAML, which the head of the play lists. SSL_CERT_FILE names the
#                             certificate authority against which the play verifies Keycloak, and the
#                             play trusts no other (ADR 0039). It runs as any user, and a second run
#                             changes nothing
#
# The commands of the VM profile work on the operator's inventory, mounted at /inventory, whose
# .sops.yaml names the age recipients to encrypt for. They run as the user who owns the inventory, and
# those that decrypt need SOPS_AGE_KEY_FILE, the file of the installation's age key (ADR 0020):
#
#   tooling ca                creates the installation's certificate authorities once (ADR 0039): the
#                             root, which lives 10 years, and the issuing authority, which it signs and
#                             which lives 2 years. ca.crt holds the root's certificate, which every
#                             workload trusts, issuing.crt the issuing authority's, and ca.sops.yaml its
#                             key, encrypted. The root's key goes encrypted to root.sops.yaml on the
#                             offline medium that the operator mounts at /offline, and nowhere else,
#                             for the recipient that .sops.yaml names for root.sops.yaml alone, whose
#                             age key stays on that medium. It refuses a recipient of the other secrets
#   tooling secrets <slug>    creates the secrets of identity, keycloak or notifications once,
#                             encrypted in group_vars/<slug>/secrets.sops.yaml: Identity's two signing
#                             keys and the secrets of its two clients at Keycloak, the password of
#                             Keycloak's first administrator, or the secret with which Notifications
#                             requests its workload tokens
#   tooling sign <name>       reads the certificate in place for the workload <name> on stdin, and prints
#                             "current" when the issuing authority issued it for <name> and it has more
#                             than 30 days to run; otherwise a new key, then its certificate and the
#                             issuing authority's, in PEM. The roles call it
#   tooling ansible-playbook <playbook> [<argument>...]
#                             runs a playbook of deploy/ansible against the inventory, such as site.yaml,
#                             which installs the set, or identity-operation.yaml
#
# identity and notifications run as root, because they read the authority's key and hand their files to
# the deployable's user.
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
# The VM profile's authorities (ADR 0039): the root, whose key stays on the operator's offline medium,
# and the issuing authority, whose key the inventory holds encrypted.
ROOT_DAYS=3650
ISSUING_DAYS=730
OFFLINE=/offline

# What Identity's instance reads: the directory that it mounts at /etc/identity, and the user of its
# image.
IDENTITY=/identity
IDENTITY_USER=65532
# What Notifications' instance reads, at /etc/notifications, and the user of its image; and the secrets
# with which the profile's deployables request workload tokens, which identity creates and the
# deployables' inputs copy.
NOTIFICATIONS=/notifications
NOTIFICATIONS_USER=65532
WORKLOAD=/workload

fail() {
  echo "tooling: $*" >&2
  exit 1
}

# field <name> <key> prints the value of <key> on the manifest's line of the deployable or the
# infrastructure product <name>, quoted as the layout standard writes it or plain.
field() {
  sed -n "s/^  $1: {\(.*\)}[[:space:]]*\$/\1/p" "$SET/version-manifest.yaml" | tr ',' '\n' |
    sed -n "s/^ *$2: *\"\{0,1\}\([^\"]*\)\"\{0,1\} *\$/\1/p"
}

# digest prints the image digest that the version manifest pins for the deployable $1.
digest() {
  field "$1" digest
}

# pinned succeeds when the version manifest pins an image of the deployable $1: a deployable of the
# set, which an installation runs.
pinned() {
  case $(digest "$1") in
    sha256:*) return 0 ;;
  esac
  return 1
}

# product prints the image of the infrastructure product $1, by the digest that the manifest pins.
product() {
  image=$(field "$1" image)
  pin=$(digest "$1")
  case $pin in
    sha256:*) ;;
    *) fail "the version manifest pins no image of $1" ;;
  esac
  [ -n "$image" ] || fail "the version manifest names no image of $1"
  echo "$image@$pin"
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
  # A deployable runs once the manifest pins its image: the set's Compose profile of the same name joins
  # the profiles that are switched on, and its image and those of the infrastructure products that it
  # needs join the environment. Identity needs PostgreSQL, Kafka, Keycloak, which applies the realm,
  # and Mailpit, through which Keycloak sends its links.
  profiles=""
  images=""
  if pinned notifications && ! pinned identity; then
    fail "compose: the version manifest pins Notifications without Identity, which issues its workload tokens"
  fi
  if pinned identity; then
    profiles="${profiles:+$profiles,}identity"
    postgres=$(product postgres)
    kafka=$(product kafka)
    keycloak=$(product keycloak)
    mailpit=$(product mailpit)
    images="${images:+$images
}IDENTITY_IMAGE=$REGISTRY/identity@$(digest identity)
POSTGRES_IMAGE=$postgres
KAFKA_IMAGE=$kafka
KEYCLOAK_IMAGE=$keycloak
MAILPIT_IMAGE=$mailpit"
  fi
  # Notifications needs what Identity does, and sends to the profile's Mailpit unless the evaluator's
  # SMTP setting names another server.
  if pinned notifications; then
    profiles="$profiles,notifications"
    images="$images
NOTIFICATIONS_IMAGE=$REGISTRY/notifications@$(digest notifications)"
  fi
  cp "$SET/compose/compose.yaml" "$SET/compose/postgres-roles.sh" "$out/"
  # The instances file holds the entries of the shipped one that name no Compose profile, and those
  # whose profile is switched on.
  awk -v on=",$profiles," '
    /^[a-z0-9-]+:/ {
      keep = 1
      if (match($0, /# profile [a-z0-9-]+/)) keep = index(on, "," substr($0, RSTART + 10, RLENGTH - 10) ",") > 0
    }
    keep || /^#/ { print }
  ' "$SET/compose/instances.yaml" > "$out/instances.yaml"
  # The installation file is the evaluator's: it is written once and never replaced.
  [ -e "$out/installation.yaml" ] || cp "$SET/compose/installation.yaml" "$out/"
  # So is the SMTP setting, which names the profile's Mailpit until the evaluator names a server of
  # their own, and the file for that server's password.
  if [ -n "$profiles" ]; then
    [ -e "$out/smtp.yaml" ] || cp "$SET/compose/smtp.yaml" "$out/"
    [ -e "$out/smtp-password" ] || (umask 077 && : > "$out/smtp-password")
  fi
  {
    echo "TOOLING_IMAGE=$TOOLING_IMAGE"
    echo "EDGE_IMAGE=$REGISTRY/edge@$edge"
    echo "VALKEY_IMAGE=$(product valkey)"
    if [ -n "$profiles" ]; then
      echo "COMPOSE_PROFILES=$profiles"
      echo "$images"
    fi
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
  # The password of Edge's user at Valkey, created once. Every installation has Valkey (ADR 0011),
  # in which Edge counts its shared limits, and Edge refuses an instances file without it (Edge
  # detailed design, section 05).
  (umask 077 && once "$STATE/secrets/valkey.password" openssl rand -hex 32)
  # The route fragments of the deployables that the installation runs: those whose image the manifest
  # pins, which Edge refuses without instances, and those that the instances file lists. The set
  # carries the fragment of every deployable, also of one that has no version yet.
  fragments=$(mktemp -d)
  for dir in "$SET"/fragments/*; do
    [ -d "$dir" ] || continue
    slug=${dir##*/}
    if pinned "$slug" || grep -q "^$slug:" /etc/contelys/instances.yaml; then
      cp -R "$dir" "$fragments/$slug"
    fi
  done
  # Edge takes every instance but its own at an IP address (Edge detailed design, section 03), so the
  # profile's name for the host gateway, host.docker.internal, becomes the address at which Edge's
  # container reaches the gateway, which this service resolves through the same host-gateway entry.
  # A file without the name passes unchanged.
  instances=$(mktemp)
  if grep -q 'address: host\.docker\.internal,' /etc/contelys/instances.yaml; then
    gateway=$(getent ahostsv4 host.docker.internal | awk 'NR == 1 { print $1 }')
    [ -n "$gateway" ] || fail "render: host.docker.internal resolves to no address"
    sed "s/address: host\.docker\.internal,/address: $gateway,/" /etc/contelys/instances.yaml > "$instances"
  else
    cp /etc/contelys/instances.yaml "$instances"
  fi
  edge render --instances "$instances" --installation /etc/contelys/installation.yaml \
    --fragments "$fragments" --contracts "$SET/contracts" --secrets "$STATE/secrets" --revision "$COMMIT" \
    --image "$EDGE_IMAGE" --out "$STATE/rendered"
  rm -rf "$fragments" "$instances"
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

# inputs <command> <directory> refuses to write a service's inputs without its mounted directory, or
# before the first rendering has created the profile's certificate authority.
inputs() {
  [ -d "$2" ] || fail "$1: mount the directory that the profile's service reads at $2"
  [ -f "$CA/ca.key" ] || fail "$1: the profile has no certificate authority yet, which the first rendering creates"
  # No other user of the host reads anything here, at any moment of the writing. Docker creates a
  # missing directory of a bind mount with mode 0755, so the directory is narrowed too.
  umask 077
  chmod 700 "$2"
}

# replace <file> writes what it reads into the file, which never holds half of it.
replace() {
  cat > "$1.new"
  mv "$1.new" "$1"
}

postgres() {
  inputs postgres /postgres
  issue /postgres/tls postgres postgres
  cp "$CA/ca.crt" /postgres/tls/ca.crt
  once /postgres/superuser-password openssl rand -hex 32
  mkdir -p /postgres/roles
  for role in "$@"; do
    case $role in
      *[!a-z0-9_]* | "") fail "postgres: $role is no name of a database role" ;;
    esac
    once "/postgres/roles/$role" openssl rand -hex 32
  done
  # The server's own processes use its socket. Every other connection takes TLS and a password.
  replace /postgres/pg_hba.conf <<HBA
local all all peer
hostssl all all all scram-sha-256
HBA
  # PostgreSQL reads its key only when its own user owns it, with no bit for others.
  chown -R 70:70 /postgres
}

keycloak() {
  inputs keycloak /keycloak
  [ -s /postgres-roles/keycloak ] || fail "keycloak: /postgres-roles/keycloak holds no password of Keycloak's database role"
  hostnames keycloak
  # Keycloak's certificate carries the name keycloak, which Edge verifies (Identity's design, section
  # 09), and Keycloak trusts the profile's authority for its mail server and Edge's internal listener.
  issue /keycloak/tls keycloak keycloak
  cp "$CA/ca.crt" /keycloak/tls/ca.crt
  once /keycloak/admin-password openssl rand -hex 32
  replace /keycloak/database-password < /postgres-roles/keycloak
  # The theme and the list of passwords of the realm, which every Keycloak server mounts (Identity ADR
  # 0001). Keycloak's container mounts their directories, so they are filled again in place.
  mkdir -p /keycloak/themes/contelys /keycloak/password-blacklists
  find /keycloak/themes/contelys -mindepth 1 -delete
  cp -R "$SET/realm/themes/contelys/." /keycloak/themes/contelys/
  cp "$SET/realm/password-blacklists/common-passwords.txt" /keycloak/password-blacklists/common-passwords.txt
  # The options that the platform team owns (Identity's design, section 09). Keycloak publishes nothing
  # but its HTTPS port, on the gateway address, where Edge and Identity reach it, so the forwarded
  # headers of any container of the host are taken: the address from which Edge's connection arrives
  # is that of Keycloak's own network.
  replace /keycloak/keycloak.conf <<CONF
hostname=https://$authentication
hostname-backchannel-dynamic=false
http-enabled=false
https-certificate-file=/run/keycloak/tls/keycloak.crt
https-certificate-key-file=/run/keycloak/tls/keycloak.key
truststore-paths=/run/keycloak/tls/ca.crt
proxy-headers=xforwarded
proxy-trusted-addresses=10.0.0.0/8,172.16.0.0/12,192.168.0.0/16
db=postgres
db-url=jdbc:postgresql://postgres:5432/keycloak?sslmode=verify-full&sslrootcert=/run/keycloak/tls/ca.crt
db-username=keycloak
health-enabled=true
# The health endpoints answer in plain HTTP on the container's loopback only, for its health check.
http-management-scheme=http
http-management-host=127.0.0.1
CONF
  # The variables of the realm's play, beside the evaluator's SMTP setting, smtp.yaml of the project.
  replace /keycloak/realm-variables.yaml <<VARIABLES
keycloak_url: https://keycloak:8445
keycloak_admin_username: admin
keycloak_admin_password_file: /keycloak/admin-password
application_origin: https://$application
back_channel_logout_url: https://edge:9444/identity/internal/v1/back-channel-logout
identity_client_secret_file: /identity/keycloak/client-secret
admin_client_secret_file: /identity/keycloak/admin-client-secret
VARIABLES
  chown -R 1000:0 /keycloak
}

mailpit() {
  inputs mailpit /mailpit
  issue /mailpit/tls mailpit mailpit
}

# valkey writes Valkey's certificate and its users. Edge's user may run the limiter's script on the
# limiter's counters and nothing else (Edge detailed design, section 05), and the file holds the hash
# of its password, without the newline that ends the password's file. The default user is off.
valkey() {
  inputs valkey /valkey
  password=$STATE/secrets/valkey.password
  [ -s "$password" ] || fail "valkey: Edge has no password at Valkey yet, which the first rendering creates"
  issue /valkey/tls valkey valkey
  cp "$CA/ca.crt" /valkey/tls/ca.crt
  hash=$(tr -d '\n' < "$password" | sha256sum | cut -d ' ' -f 1)
  printf 'user default off\nuser edge on #%s resetkeys ~plugin-limit-count:* resetchannels -@all +eval +evalsha +pttl +set +incrby\n' \
    "$hash" | replace /valkey/users.acl
  chown -R 999:999 /valkey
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
  inputs identity "$IDENTITY"
  [ -n "${IDENTITY_DATABASE_URL:-}" ] && [ -n "${IDENTITY_KAFKA_BROKERS:-}" ] && [ -n "${IDENTITY_KEYCLOAK_URL:-}" ] && [ -n "${IDENTITY_EDGE_URL:-}" ] ||
    fail "identity: IDENTITY_DATABASE_URL, IDENTITY_KAFKA_BROKERS, IDENTITY_KEYCLOAK_URL and IDENTITY_EDGE_URL name what Identity reaches, which the profile does not hold yet"
  [ -s "${IDENTITY_DATABASE_PASSWORD_FILE:-}" ] ||
    fail "identity: IDENTITY_DATABASE_PASSWORD_FILE names the file that holds the password of Identity's database role"
  hostnames identity
  chown "$IDENTITY_USER:$IDENTITY_USER" "$IDENTITY"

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
  replace "$IDENTITY/secrets/database-password" < "$IDENTITY_DATABASE_PASSWORD_FILE"
  # The access files of the deployables that the manifest pins, which Identity reads as configuration
  # (ADR 0058). A deployable that the installation does not run would otherwise be registered, and a
  # disable would wait for its acknowledgement for ever (design section 07).
  rm -rf "$IDENTITY/access.new"
  mkdir "$IDENTITY/access.new"
  for file in "$SET"/access/*.yaml; do
    slug=${file##*/}
    if pinned "${slug%.yaml}"; then cp "$file" "$IDENTITY/access.new/"; fi
  done
  rm -rf "$IDENTITY/access"
  mv "$IDENTITY/access.new" "$IDENTITY/access"
  # The secret of each deployable that the manifest pins and that an access file of the set names as a
  # caller, created once: Identity's configuration lists its digest (design section 06), and the
  # deployable's inputs copy it. The library reads the secret without the newline that ends its file.
  [ -d "$WORKLOAD" ] || fail "identity: mount the directory of the workload secrets at $WORKLOAD"
  chmod 700 "$WORKLOAD"
  digests=""
  for slug in $(sed -n 's/^  [A-Za-z]*: *\[\(.*\)\] *$/\1/p' "$SET"/access/*.yaml | tr ',' '\n' | tr -d ' ' | sort -u); do
    if [ "$slug" = identity ] || ! pinned "$slug"; then continue; fi
    once "$WORKLOAD/$slug" openssl rand -hex 32
    digests="${digests:+$digests, }$slug: [$(tr -d '\n' < "$WORKLOAD/$slug" | sha256sum | cut -d ' ' -f 1)]"
  done
  # The configuration, at the revision of the set.
  replace "$IDENTITY/config.yaml" <<CONFIG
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
secret_digests: {$digests}
CONFIG
  chown -R "$IDENTITY_USER:$IDENTITY_USER" "$IDENTITY"
  chmod -R go-rwx "$IDENTITY"
}

# smtp <key> prints a value of the evaluator's SMTP setting, /etc/contelys/smtp.yaml, in the form of
# the realm's play: one "key: value" per line under smtp.
smtp() {
  sed -n "s/^  $1: *\"\{0,1\}\([^\"#]*[^\" #]\)\"\{0,1\} *\(#.*\)\{0,1\}$/\1/p" /etc/contelys/smtp.yaml
}

notifications() {
  inputs notifications "$NOTIFICATIONS"
  [ -n "${NOTIFICATIONS_DATABASE_URL:-}" ] && [ -n "${NOTIFICATIONS_KAFKA_BROKERS:-}" ] && [ -n "${NOTIFICATIONS_EDGE_URL:-}" ] ||
    fail "notifications: NOTIFICATIONS_DATABASE_URL, NOTIFICATIONS_KAFKA_BROKERS and NOTIFICATIONS_EDGE_URL name what Notifications reaches, which the profile does not hold yet"
  [ -s "${NOTIFICATIONS_DATABASE_PASSWORD_FILE:-}" ] ||
    fail "notifications: NOTIFICATIONS_DATABASE_PASSWORD_FILE names the file that holds the password of Notifications' database role"
  [ -s "$WORKLOAD/notifications" ] ||
    fail "notifications: $WORKLOAD/notifications holds no workload secret, which tooling identity creates"
  # send.paused, which the steps after a restore set (Notifications' design, section 10), and which a
  # running instance applies without a restart.
  paused=${NOTIFICATIONS_SEND_PAUSED:-false}
  case $paused in
    true | false) ;;
    *) fail "notifications: NOTIFICATIONS_SEND_PAUSED is $paused, not true or false" ;;
  esac
  hostnames notifications
  host=$(smtp host)
  port=$(smtp port)
  from=$(smtp from)
  tls=$(smtp tls)
  username=$(smtp username)
  [ -n "$host" ] && [ -n "$port" ] && [ -n "$from" ] || fail "notifications: the SMTP setting names no host, port and from"
  # The setting's plain is Notifications' none, which every instance also reports as a warning.
  case $tls in
    starttls | implicit) ;;
    plain)
      # The profile's own Mailpit takes STARTTLS from the profile's authority, so it is never sent
      # to without TLS (Notifications' design, section 10).
      [ "$host" != mailpit ] || fail "notifications: the profile's Mailpit takes STARTTLS, so name tls: starttls for it"
      tls=none
      echo "tooling: WARNING: the SMTP setting's tls is plain, so Notifications sends every email to $host without TLS" >&2
      ;;
    *) fail "notifications: the SMTP setting's tls is $tls, not starttls, implicit or plain" ;;
  esac
  [ -z "$username" ] || [ "$tls" != none ] || fail "notifications: the SMTP setting names a username without TLS"
  chown "$NOTIFICATIONS_USER:$NOTIFICATIONS_USER" "$NOTIFICATIONS"

  # Notifications' certificate, for the name notifications, and the authority that it trusts, which
  # also verifies the profile's Mailpit beside the public authorities (ADR 0039).
  issue "$NOTIFICATIONS/tls" notifications notifications
  cp "$CA/ca.crt" "$NOTIFICATIONS/tls/ca.crt"
  mkdir -p "$NOTIFICATIONS/secrets"
  replace "$NOTIFICATIONS/secrets/workload-secret" < "$WORKLOAD/notifications"
  replace "$NOTIFICATIONS/secrets/database-password" < "$NOTIFICATIONS_DATABASE_PASSWORD_FILE"
  credential=""
  if [ -n "$username" ]; then
    [ -s /etc/contelys/smtp-password ] || fail "notifications: the SMTP setting names a username, and smtp-password beside it is empty"
    replace "$NOTIFICATIONS/secrets/smtp-password" < /etc/contelys/smtp-password
    credential="
  username: \"$username\"
  password_file: /etc/notifications/secrets/smtp-password"
  else
    rm -f "$NOTIFICATIONS/secrets/smtp-password"
  fi
  # The configuration, at the revision of the set. The profile's Kafka takes no TLS, and the keys
  # without an installation's value take the provisional values of deploy/ansible/roles/notifications/
  # defaults/main.yaml (Notifications' design, section 10).
  replace "$NOTIFICATIONS/config.yaml" <<CONFIG
revision: $COMMIT
listen: ":8443"
tls:
  certificate: /etc/notifications/tls/notifications.crt
  key: /etc/notifications/tls/notifications.key
  authority: /etc/notifications/tls/ca.crt
database:
  url: "$NOTIFICATIONS_DATABASE_URL"
  password_file: /etc/notifications/secrets/database-password
kafka:
  brokers: ["$NOTIFICATIONS_KAFKA_BROKERS"]
internal:
  url: "$NOTIFICATIONS_EDGE_URL"
  secret_file: /etc/notifications/secrets/workload-secret
smtp:
  host: "$host"
  port: $port
  tls: $tls
  ca: /etc/notifications/tls/ca.crt
  from: "$from"$credential
  timeouts: {connect: 10s, command: 30s, content: 60s}
email:
  enabled: true
send: {paused: $paused, concurrency: 4, attempts: 5, backoff: {first: 1m, longest: 1h}}
links:
  base: https://$application
retention: {personalData: 720h, identities: 384h}
CONFIG
  chown -R "$NOTIFICATIONS_USER:$NOTIFICATIONS_USER" "$NOTIFICATIONS"
  chmod -R go-rwx "$NOTIFICATIONS"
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

# The operator's inventory of the VM profile.
INVENTORY=/inventory

# inventory <command> refuses a command of the VM profile without the operator's inventory and the age
# recipients to encrypt for.
inventory() {
  [ -d "$INVENTORY" ] || fail "$1: mount the operator's inventory at $INVENTORY"
  [ -f "$INVENTORY/.sops.yaml" ] || fail "$1: $INVENTORY/.sops.yaml names no age recipient to encrypt for"
  # Nothing that a command writes is readable by another user, at any moment of the writing.
  umask 077
}

# encrypt <path> [<destination>] encrypts the YAML that it reads for the recipients that the
# inventory's .sops.yaml names for <path>, and writes it to <destination>, by default <path> in the
# inventory, which never holds half of it. The plain text never reaches a file.
encrypt() {
  to=${2:-$INVENTORY/$1}
  sops --config "$INVENTORY/.sops.yaml" encrypt --filename-override "$INVENTORY/$1" \
    --input-type yaml --output-type yaml /dev/stdin > "$to.new"
  mv "$to.new" "$to"
}

# indented <key> <command>... prints the command's output as the YAML block <key>.
indented() {
  key=$1
  shift
  out=$("$@")
  printf '%s: |\n%s\n' "$key" "$(printf '%s\n' "$out" | sed 's/^/  /')"
}

installation_ca() {
  inventory ca
  if [ -e "$INVENTORY/ca.crt" ] || [ -e "$INVENTORY/ca.sops.yaml" ]; then
    echo "tooling: the installation has its certificate authority, which stays as it is"
    return
  fi
  [ -d "$OFFLINE" ] || fail "ca: mount the offline medium that is to keep the root authority's key at $OFFLINE"
  [ ! -e "$OFFLINE/root.sops.yaml" ] || fail "ca: $OFFLINE holds the key of another root authority already"
  dir=$(mktemp -d)
  trap 'rm -rf "$dir"' EXIT
  openssl req -x509 -new -noenc -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
    -keyout "$dir/root.key" -out "$dir/ca.crt" -days "$ROOT_DAYS" -subj "/CN=Contelys installation root authority" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign"
  openssl req -x509 -new -noenc -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
    -CA "$dir/ca.crt" -CAkey "$dir/root.key" -keyout "$dir/issuing.key" -out "$dir/issuing.crt" \
    -days "$ISSUING_DAYS" -subj "/CN=Contelys installation issuing authority" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" -addext "keyUsage=critical,keyCertSign,cRLSign"
  indented root_key cat "$dir/root.key" | encrypt root.sops.yaml "$dir/root.sops.yaml"
  indented ca_key cat "$dir/issuing.key" | encrypt ca.sops.yaml "$dir/ca.sops.yaml"
  # The root's key opens with an age key of its own, which stays on the offline medium, and never with
  # the installation's, which opens every other secret (ADR 0039).
  # SOPS writes each age recipient as "recipient: age1…", with or without the dash of its list item.
  sed -n 's/^[ -]*recipient: *//p' "$dir/ca.sops.yaml" > "$dir/installation-recipients"
  [ -s "$dir/installation-recipients" ] || fail "ca: found no age recipient in the encrypted issuing key"
  if sed -n 's/^[ -]*recipient: *//p' "$dir/root.sops.yaml" | grep -qFx -f "$dir/installation-recipients"; then
    fail "ca: .sops.yaml encrypts root.sops.yaml for a recipient of the installation's secrets; give root.sops.yaml a rule of its own, for an age key that stays on the offline medium"
  fi
  replace "$OFFLINE/root.sops.yaml" < "$dir/root.sops.yaml"
  replace "$INVENTORY/ca.sops.yaml" < "$dir/ca.sops.yaml"
  cp "$dir/issuing.crt" "$INVENTORY/issuing.crt"
  cp "$dir/ca.crt" "$INVENTORY/ca.crt"
  chmod 644 "$INVENTORY/issuing.crt" "$INVENTORY/ca.crt"
  echo "tooling: wrote ca.crt, the root authority's certificate, issuing.crt and ca.sops.yaml, the issuing"
  echo "authority's certificate and its key encrypted for the recipients of .sops.yaml, and"
  echo "$OFFLINE/root.sops.yaml, the root authority's key, encrypted for its own recipient, which stays on the"
  echo "offline medium"
}

secrets() {
  inventory secrets
  file=group_vars/$1/secrets.sops.yaml
  case $1 in
    identity | keycloak | notifications) ;;
    *) fail "secrets: tooling creates the secrets of identity, keycloak and notifications" ;;
  esac
  if [ -e "$INVENTORY/$file" ]; then
    echo "tooling: $file exists, and stays as it is"
    return
  fi
  mkdir -p "$INVENTORY/group_vars/$1"
  case $1 in
    identity)
      internal=$(indented identity_internal_signing_key openssl genpkey -algorithm ed25519)
      workload=$(indented identity_workload_signing_key openssl genpkey -algorithm ed25519)
      printf '%s\n%s\nidentity_client_secret: %s\nidentity_admin_client_secret: %s\n' \
        "$internal" "$workload" "$(openssl rand -hex 32)" "$(openssl rand -hex 32)" | encrypt "$file"
      ;;
    keycloak)
      printf 'keycloak_admin_password: %s\n' "$(openssl rand -hex 32)" | encrypt "$file"
      ;;
    notifications)
      printf 'notifications_workload_secret: %s\n' "$(openssl rand -hex 32)" | encrypt "$file"
      ;;
  esac
  echo "tooling: wrote $file, encrypted for the recipients of .sops.yaml"
}

sign() {
  inventory sign
  [ -f "$INVENTORY/ca.crt" ] && [ -f "$INVENTORY/issuing.crt" ] && [ -f "$INVENTORY/ca.sops.yaml" ] ||
    fail "sign: the installation has no certificate authority yet, which tooling ca creates"
  case $1 in
    *[!a-z0-9.-]* | "") fail "sign: $1 is no name of a workload" ;;
  esac
  dir=$(mktemp -d)
  trap 'rm -rf "$dir"' EXIT
  cat > "$dir/current.pem"
  # The first certificate of the file in place is the workload's own. The checks fail quietly: a
  # certificate that fails one is issued again.
  if [ -s "$dir/current.pem" ] && openssl x509 -in "$dir/current.pem" -out "$dir/current.crt" 2>/dev/null &&
    openssl verify -CAfile "$INVENTORY/ca.crt" -untrusted "$INVENTORY/issuing.crt" "$dir/current.crt" >/dev/null 2>&1 &&
    openssl x509 -in "$dir/current.crt" -noout -checkend "$RENEW_SECONDS" >/dev/null 2>&1 &&
    openssl x509 -in "$dir/current.crt" -noout -ext subjectAltName 2>/dev/null | grep -Eq "(^|[ ,])DNS:$1(,|\$)"; then
    echo current
    return
  fi
  sops --config "$INVENTORY/.sops.yaml" decrypt --extract '["ca_key"]' "$INVENTORY/ca.sops.yaml" > "$dir/ca.key"
  openssl req -x509 -new -noenc -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
    -CA "$INVENTORY/issuing.crt" -CAkey "$dir/ca.key" -keyout "$dir/$1.key" -out "$dir/$1.crt" \
    -days "$DAYS" -subj "/CN=$1" -addext "subjectAltName=DNS:$1" -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=serverAuth,clientAuth"
  cat "$dir/$1.key" "$dir/$1.crt" "$INVENTORY/issuing.crt"
}

playbook() {
  [ -f "$INVENTORY/hosts.yaml" ] || fail "ansible-playbook: mount the operator's inventory, with its hosts.yaml, at $INVENTORY"
  [ -n "${SOPS_AGE_KEY_FILE:-}" ] && [ -r "$SOPS_AGE_KEY_FILE" ] ||
    fail "ansible-playbook: SOPS_AGE_KEY_FILE names no age key that decrypts the inventory's secrets"
  cd "$SET/deploy/ansible"
  # Ansible runs as the realm's play does: its home is writable for whichever user runs it.
  HOME=${HOME:-/tmp} ANSIBLE_HOME=/tmp/.ansible ANSIBLE_LOCAL_TEMP=/tmp/.ansible \
    ANSIBLE_CONFIG="$SET/deploy/ansible/ansible.cfg" exec ansible-playbook -i "$INVENTORY/hosts.yaml" "$@"
}

case "${1:-}" in
  compose) [ $# -eq 2 ] || fail "usage: tooling compose <dir>"; compose "$2" ;;
  render) [ $# -eq 1 ] || fail "usage: tooling render"; render ;;
  confirm) [ $# -eq 1 ] || fail "usage: tooling confirm"; confirm ;;
  # Not render && confirm: within an AND-OR list sh ignores set -e, also in the functions it calls.
  apply) [ $# -eq 1 ] || fail "usage: tooling apply"; render; confirm ;;
  certificate) [ $# -eq 2 ] || fail "usage: tooling certificate <name>"; certificate "$2" ;;
  postgres) [ $# -ge 2 ] || fail "usage: tooling postgres <role>..."; shift; postgres "$@" ;;
  keycloak) [ $# -eq 1 ] || fail "usage: tooling keycloak"; keycloak ;;
  mailpit) [ $# -eq 1 ] || fail "usage: tooling mailpit"; mailpit ;;
  valkey) [ $# -eq 1 ] || fail "usage: tooling valkey"; valkey ;;
  identity) [ $# -eq 1 ] || fail "usage: tooling identity"; identity ;;
  notifications) [ $# -eq 1 ] || fail "usage: tooling notifications"; notifications ;;
  realm) [ $# -ge 2 ] || fail "usage: tooling realm <file of variables>..."; shift; realm "$@" ;;
  ca) [ $# -eq 1 ] || fail "usage: tooling ca"; installation_ca ;;
  secrets) [ $# -eq 2 ] || fail "usage: tooling secrets identity|keycloak|notifications"; secrets "$2" ;;
  sign) [ $# -eq 2 ] || fail "usage: tooling sign <name>"; sign "$2" ;;
  ansible-playbook) [ $# -ge 2 ] || fail "usage: tooling ansible-playbook <playbook> [<argument>...]"; shift; playbook "$@" ;;
  *) fail "usage: tooling compose <dir> | render | confirm | apply | certificate <name> | postgres <role>... | keycloak | mailpit | identity | notifications | realm <file>... | ca | secrets identity|keycloak|notifications | sign <name> | ansible-playbook <playbook> [<argument>...]" ;;
esac
