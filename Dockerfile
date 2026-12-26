# syntax=docker/dockerfile:1
ARG BASE_IMAGE=oven/bun:1-debian
FROM ${BASE_IMAGE} AS builder
ARG BW_VERSION
ARG CHROMIUM_SHA
USER root
WORKDIR /opt/betterwright
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates unzip \
    && groupadd -g 10000 betterwright && useradd -u 10000 -g 10000 -m -d /home/betterwright -s /bin/sh betterwright \
    && chown 10000:10000 /opt/betterwright
COPY .generated/betterwright.tgz /tmp/betterwright.tgz
USER 10000:10000
ENV HOME=/home/betterwright
RUN printf '{"private":true,"dependencies":{"betterwright":"file:/tmp/betterwright.tgz"},"overrides":{"ws@8.21.0":"^8.23.0"}}\n' > package.json \
    && bun install --production \
    && test "$(bun -e 'console.log(require("./node_modules/betterwright/package.json").version)')" = "$BW_VERSION" \
    && bun -e 'const r=require("node:module").createRequire(require.resolve("./node_modules/betterwright/package.json")); const p=r("./package.json"); if(p.optionalDependencies?.ws==="8.21.0"){const v=r("ws/package.json").version; const [major,minor]=v.split(".").map(Number); if(major!==8||minor<23) throw Error("ws security override not applied"); console.log("ws security version: "+v)}' \
    && ./node_modules/.bin/betterwright setup \
    && test -x "$HOME/.betterwright/chromium/linux-x64/betterchromium" \
    && bun -e 'const r=require(process.env.HOME+"/.betterwright/chromium/linux-x64/.betterwright-install.json"); if(r.sha256!==process.env.CHROMIUM_SHA) process.exit(1)'

FROM ${BASE_IMAGE} AS runtime
ARG BASE_IMAGE
ARG BW_VERSION
ARG CHROMIUM_SHA
ARG CHROMIUM_TAG
ARG RECIPE_HASH
ARG UPSTREAM_HASH
USER root
ENV TZ=Europe/Amsterdam \
    HOME=/home/betterwright \
    BETTERWRIGHT_HOME=/home/betterwright/.betterwright \
    BETTERWRIGHT_CHROMIUM_ROOT=/opt/betterchromium \
    BETTERWRIGHT_BACKEND=chromium-fork \
    PATH=/opt/betterwright/node_modules/.bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
COPY --from=builder /opt/betterwright/ /opt/betterwright/
COPY --from=builder /home/betterwright/.betterwright/chromium/ /opt/betterchromium/
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get dist-upgrade -y \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates tzdata ffmpeg util-linux \
    && DEBIAN_FRONTEND=noninteractive bun /opt/betterwright/node_modules/playwright-core/cli.js install-deps chromium \
    && rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/* \
    && groupadd -g 10000 betterwright && useradd -u 10000 -g 10000 -m -d /home/betterwright -s /bin/sh betterwright \
    && chmod 0700 /home/betterwright \
    && install -d -m 0700 -o 10000 -g 10000 /home/betterwright/.betterwright \
    && install -m 0600 -o 10000 -g 10000 /dev/null /home/betterwright/.betterwright/.container-volume \
    && chown -R root:root /opt/betterwright /opt/betterchromium \
    && chmod -R go-w /opt/betterwright /opt/betterchromium
COPY scripts/entrypoint.sh /usr/local/bin/betterwright-entrypoint
RUN chmod 0755 /usr/local/bin/betterwright-entrypoint
LABEL org.opencontainers.image.title="BetterWright Docker" \
      org.opencontainers.image.source="https://github.com/bruvv/betterwright-docker" \
      org.opencontainers.image.version="$BW_VERSION" \
      org.opencontainers.image.base.name="$BASE_IMAGE" \
      io.betterwright.chromium.tag="$CHROMIUM_TAG" \
      io.betterwright.chromium.archive-sha256="$CHROMIUM_SHA" \
      io.betterwright.upstream-key="$UPSTREAM_HASH" \
      io.betterwright.recipe-key="$RECIPE_HASH"
USER 10000:10000
WORKDIR /home/betterwright
STOPSIGNAL SIGTERM
ENTRYPOINT ["/usr/local/bin/betterwright-entrypoint"]
CMD ["idle"]
