# egress-proxy — prebuilt L7 sidecar image. See README.md; the reason for each
# squid setting is in squid.conf's comments.

FROM debian:bookworm-slim

# Recommended packages are left out. jq is the only external command
# --print-proxy-acl and egress-proxy-bake use; bash is already part of the
# base image's essential set (init-project-firewall.sh has a bash shebang).
RUN apt-get update \
    && apt-get install -y --no-install-recommends squid jq \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# The container runs read_only: /var/spool/squid and /run have to exist
# before the tmpfs mounts land on top of them, and /var/log/squid is the
# mount point for the named volume the access log lives on.
RUN mkdir -p /var/spool/squid /var/log/squid /run

# init-project-firewall.sh and the three firewall.json templates come from
# images/shared/egress-guard, outside this build context, so they arrive as a
# named build context: `--build-context egress-guard=images/shared/egress-guard`
# (GitHub Actions: docker/build-push-action's build-contexts input). Without
# it, the COPY below fails.
COPY --from=egress-guard scripts/init-project-firewall.sh /usr/local/bin/init-project-firewall.sh
COPY --from=egress-guard templates/firewall.json templates/firewall.audit.json templates/firewall.example.json /usr/share/egress-guard/templates/
COPY squid.conf /etc/squid/squid.conf
COPY bin/egress-proxy-bake /usr/local/bin/egress-proxy-bake

# The three files egress-proxy-bake writes are proxy:proxy so it can run
# under `USER proxy`; see the comment at the top of bin/egress-proxy-bake.
RUN chown root:root /usr/local/bin/init-project-firewall.sh \
    && chmod 755 /usr/local/bin/init-project-firewall.sh \
    && chown root:root /usr/share/egress-guard/templates/*.json \
    && chmod 644 /usr/share/egress-guard/templates/*.json \
    && chmod 755 /usr/local/bin/egress-proxy-bake \
    && touch /etc/squid/allowed-domains.txt /etc/squid/port-acl.conf \
    && chown proxy:proxy /etc/squid/allowed-domains.txt /etc/squid/port-acl.conf /etc/squid/squid.conf

EXPOSE 3128

# Runs as proxy (uid 13) from the start rather than letting Squid drop
# privileges into it: with every capability dropped at the container level,
# Squid's own privilege-drop step has nothing to drop into and segfaults.
# http_port 3128 is unprivileged, so starting here costs nothing.
USER proxy

ENTRYPOINT ["squid", "-N", "-f", "/etc/squid/squid.conf"]
