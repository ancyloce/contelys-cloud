# check=skip=CopyIgnoredFile
# The allowlist in Dockerfile.dockerignore decides what COPY . brings in.

# contelys/tooling: what an installation needs besides the deployables' images (ADR 0058), taken
# from the commits that the submodule pointers record. Built from the root of the parent repository.
# Until a CI job builds it for every commit on main (issue 02), build it locally:
#
#   docker build -f deploy/tooling/Dockerfile --build-arg COMMIT="$(git rev-parse HEAD)" \
#     --tag "contelys/tooling:$(git rev-parse HEAD)" .
#
# It carries what rendering needs so far: Edge's renderer, the version manifest, the route fragments
# and the OpenAPI contracts of the set, the Compose profile and OpenSSL for the evaluation profile's
# certificate authority. Since Identity's ticket 22 it also carries Identity's realm definition, the
# access files of the set, and ansible-core with the Keycloak collection, which apply the realm; the
# Compose profile's PostgreSQL, Kafka, Keycloak and Mailpit, by the images that the manifest's section
# infrastructure pins; and the deployment of the VM profile: the playbooks and roles of deploy/ansible
# with the collections community.docker and community.sops, sops and age for the operator's secrets,
# the SSH client, and Edge's, Identity's and Notifications' alert rules.

# Edge's renderer, built from Edge's sub-repository (ADR 0067).
FROM golang:1.27.0-trixie@sha256:df98008ecd2b0ecc9f0a94d1b07e3564a9c92b555369b33d9b5f60d0765b2db7 AS renderer
WORKDIR /src
COPY platform/edge/go.mod platform/edge/go.sum ./
RUN GOWORK=off go mod download
COPY platform/edge/cmd ./cmd
COPY platform/edge/internal ./internal
RUN CGO_ENABLED=0 GOWORK=off go build -trimpath -o /out/edge ./cmd/edge

# The route fragment of every deployable that has one, at <slug>/route-fragment.yaml.
FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS fragments
COPY . /set
RUN mkdir -p /out/fragments && \
    for fragment in /set/services/*/route-fragment.yaml /set/platform/*/route-fragment.yaml /set/apps/*/route-fragment.yaml; do \
      [ -f "$fragment" ] || continue; \
      slug="$(basename "$(dirname "$fragment")")"; \
      mkdir -p "/out/fragments/$slug" && cp "$fragment" "/out/fragments/$slug/"; \
    done

# sops and age as their projects publish them, checked against the digests of their releases, with
# their licences: sops under the MPL-2.0 and age under the BSD-3-Clause. They encrypt and decrypt the
# operator's secrets of the VM profile, which Git holds encrypted (ADR 0020). sops ships unmodified, and
# a file beside its licence says where the exact source of its version can be obtained (ADR 0059).
FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS secrets
ADD --checksum=sha256:e5bec3346a873ae91d871550f3e698c1aad962aff462a080e40f25fde17fef6b \
    https://github.com/getsops/sops/releases/download/v3.13.3/sops-v3.13.3.linux.amd64 /out/bin/sops
ADD --checksum=sha256:1f256ecad192880510e84ad60474eab7589218784b9a50bc7ceee34c2b91f1d5 \
    https://raw.githubusercontent.com/getsops/sops/v3.13.3/LICENSE /out/doc/sops/LICENSE
ADD --checksum=sha256:cbe24006683f8eb669266162894b9a522a1af52f2665fbc63a4bb032ed26ac10 \
    https://github.com/FiloSottile/age/releases/download/v1.3.2/age-v1.3.2-linux-amd64.tar.gz /tmp/age.tar.gz
RUN tar -xzf /tmp/age.tar.gz -C /tmp && \
    install -m 0755 /tmp/age/age /tmp/age/age-keygen /out/bin/ && \
    install -D -m 0644 /tmp/age/LICENSE /out/doc/age/LICENSE && \
    chmod 0755 /out/bin/sops && \
    printf '%s\n' \
      'sops v3.13.3, the unmodified binary that its project publishes, is under the Mozilla Public License 2.0 (LICENSE).' \
      'Its exact source is the tag v3.13.3 of https://github.com/getsops/sops,' \
      'also as the archive https://github.com/getsops/sops/archive/refs/tags/v3.13.3.tar.gz.' \
      > /out/doc/sops/SOURCE

# HAProxy, which the role edge runs beside each Edge instance from the image that the version manifest
# pins (ADR 0070), ships unmodified under the GPL-2.0, with parts under the LGPL-2.1. The tooling image
# carries its licences and the exact source of its version: the project's archive, checked against the
# digest that the project publishes (ADR 0059).
FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS haproxy-source
ADD --checksum=sha256:56d08f65cfa756e95e8b64b76e28bdd5163c52d8a633dfa6a553f641e575698e \
    https://www.haproxy.org/download/3.2/src/haproxy-3.2.28.tar.gz /out/doc/haproxy/haproxy-3.2.28.tar.gz
RUN tar -xzf /out/doc/haproxy/haproxy-3.2.28.tar.gz -C /tmp \
      haproxy-3.2.28/LICENSE haproxy-3.2.28/doc/gpl.txt haproxy-3.2.28/doc/lgpl.txt && \
    chmod 0644 /out/doc/haproxy/haproxy-3.2.28.tar.gz && \
    install -m 0644 /tmp/haproxy-3.2.28/LICENSE /tmp/haproxy-3.2.28/doc/gpl.txt /tmp/haproxy-3.2.28/doc/lgpl.txt /out/doc/haproxy/ && \
    printf '%s\n' \
      'HAProxy 3.2.28, the unmodified program of the image docker.io/library/haproxy:3.2.28-alpine that the' \
      'version manifest pins, is under the GPL-2.0, with parts under the LGPL-2.1 (LICENSE, gpl.txt, lgpl.txt).' \
      'Its exact source is haproxy-3.2.28.tar.gz beside this file, which https://www.haproxy.org/download/3.2/src/' \
      'publishes.' \
      > /out/doc/haproxy/SOURCE

# The Python with which Identity's scenarios apply the realm's play, by the same index digest as
# services/identity/test/scenario/ansible/Dockerfile: Debian trixie, with the OpenSSL that the
# evaluation profile's certificate authority uses.
FROM python:3.13-slim@sha256:7249d5587b78209a006dc4a3b5340678f84ea729239193aa559962cd8c1fce50
# ansible-core with every package that it needs, and the collection middleware_automation.keycloak
# without the collections that it names for its roles, each at the exact version of the two files of
# Identity's scenarios, so that an installation applies the realm with what the scenarios tested (ADR
# 0058). ansible-core and the collection's modules are under the GPL-3.0. They ship unmodified, as
# programs that Contelys's code runs across a process boundary, in source, and with the licence beside
# each: the collection itself brings its Apache-2.0 licence alone (ADR 0059). The empty directory is the
# one that the play searches for further certificate authorities.
COPY services/identity/test/scenario/ansible/requirements.txt services/identity/test/scenario/ansible/requirements.yml /opt/contelys/ansible/
RUN openssl version && \
    pip install --no-cache-dir --no-deps -r /opt/contelys/ansible/requirements.txt && \
    ansible-galaxy collection install --no-deps -p /usr/share/ansible/collections -r /opt/contelys/ansible/requirements.yml && \
    collection=/usr/share/ansible/collections/ansible_collections/middleware_automation/keycloak && \
    mkdir "$collection/LICENSES" /opt/contelys/no-authorities && \
    cp /usr/local/lib/python3.13/site-packages/ansible_core-*.dist-info/licenses/COPYING "$collection/LICENSES/GPL-3.0-or-later.txt"
# The deployment of the VM profile: the SSH client of Debian's release, at its exact version, through
# which Ansible reaches the hosts, and the collections that its roles call, at the versions of
# deploy/ansible/requirements.yml. community.docker runs the containers and community.sops decrypts the
# operator's secrets. Their modules are under the GPL-3.0 and ship unmodified, with their licences, as
# ansible-core does (ADR 0059).
COPY deploy/ansible/requirements.yml /opt/contelys/deploy/ansible/requirements.yml
RUN apt-get update && \
    apt-get install -y --no-install-recommends openssh-client=1:10.0p1-7+deb13u4 && \
    rm -rf /var/lib/apt/lists/* && \
    ansible-galaxy collection install --no-deps -p /usr/share/ansible/collections -r /opt/contelys/deploy/ansible/requirements.yml
COPY --from=secrets /out/bin/ /usr/local/bin/
COPY --from=secrets /out/doc/ /usr/share/doc/
COPY --from=haproxy-source /out/doc/ /usr/share/doc/
# The commit of the parent repository that the image was built from, which is the configuration
# revision; the image's own reference, which the Compose profile runs; and the registry of the
# deployables' images, under the owner's personal account (D2).
ARG COMMIT=unknown
ARG TOOLING_IMAGE=contelys/tooling:${COMMIT}
ARG REGISTRY=ghcr.io/ancyloce
ENV COMMIT=${COMMIT} TOOLING_IMAGE=${TOOLING_IMAGE} REGISTRY=${REGISTRY}
COPY --from=renderer /out/edge /usr/local/bin/edge
COPY --from=fragments /out/fragments /opt/contelys/fragments
COPY version-manifest.yaml /opt/contelys/version-manifest.yaml
# The renderer checks every path of a fragment against its deployable's contract (Edge ADR 0004).
COPY contracts/openapi /opt/contelys/contracts
# The access files of the set, which Identity and Organization Access read as configuration (ADR 0058),
# and Identity's realm definition: the play, and the themes and the list of passwords that every
# Keycloak server mounts (Identity ADR 0001).
COPY contracts/access /opt/contelys/access
COPY services/identity/realm /opt/contelys/realm
# Edge's, Identity's and Notifications' alert rules, which their roles install where the platform's
# Prometheus loads them. Edge's role is to install Edge's (Edge's ticket 23).
COPY platform/edge/alerts/edge.rules.yaml /opt/contelys/alerts/edge.rules.yaml
COPY services/identity/alerts/identity.rules.yaml /opt/contelys/alerts/identity.rules.yaml
COPY services/notifications/alerts/notifications.rules.yaml /opt/contelys/alerts/notifications.rules.yaml
COPY deploy/ansible /opt/contelys/deploy/ansible
COPY deploy/compose/compose.yaml deploy/compose/instances.yaml deploy/compose/installation.yaml deploy/compose/smtp.yaml \
     deploy/compose/postgres-roles.sh /opt/contelys/compose/
COPY deploy/tooling/tooling.sh /usr/local/bin/tooling
ENTRYPOINT ["/usr/local/bin/tooling"]
