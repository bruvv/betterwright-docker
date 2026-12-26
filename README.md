# BetterWright Docker (unofficial)

Linux AMD64 image packaging the upstream [BetterWright](https://github.com/BetterWright/betterwright) npm stable release and the checksum-pinned BetterChromium runtime. This is a third-party packaging project, not affiliated with BetterWright. Original upstream licenses and notices remain in the distribution. No personal data, profiles, or credentials are distributed in the image.

## Requirements

- Docker Engine and Compose, Linux AMD64.
- Unprivileged user namespaces available to UID 10000.
- Microsoft's official Playwright [Chromium Docker seccomp profile](https://playwright.dev/docs/docker#crawling-and-scraping) or your existing working verified local copy.
- Public GHCR access once the first successful build and package visibility setup are complete.

Use the supplied generic [compose.yaml](compose.yaml). Its default network is **none** (offline). No ports, devices, Docker socket, host directories, or secrets are exposed.

If you do not already have the official seccomp profile:

```sh
curl -fsSL https://raw.githubusercontent.com/microsoft/playwright/ae935a43d9e376e4759548f6b3c6905c7b282333/utils/docker/seccomp_profile.json -o seccomp_profile.json
printf '%s\n' 'cc3e61cabda6bbc1e53e54d27ba4d55a9d3be829b6dd1a596f4a7b31b1cc7849  seccomp_profile.json' | sha256sum -c -
```

With a pre-existing compatible file, set BETTERWRIGHT_SECCOMP in a private local .env file or adjust the Compose path. Do not copy secrets into this repository.

## Usage

First confirm the public package and a successful build in Actions. Then:

```sh
docker compose pull
docker compose config
docker compose up -d
docker compose exec -T betterwright betterwright --version
docker compose exec -T betterwright betterwright run --no-daemon --no-ad-block --close -c 'await page.goto("data:text/html,<title>BetterWright</title>"); return page.title()'
```

The foreground entrypoint keeps the container running without exposing a server.
The official CLI starts its own persistent browser sessions on demand when
called without --no-daemon. The wrapper closes all sessions on SIGTERM.
To run the same isolated single-shot task instead, use the official CLI command
as the Compose command (and turn off restart if it should remain stopped).

For ordinary website access only, explicitly enable Docker bridge networking
in your private configuration (BETTERWRIGHT_NETWORK=bridge). Untrusted pages
must not be given access to private services. BetterWright documents browser
network policy settings and configuration in its [official documentation](https://github.com/BetterWright/betterwright/tree/main/docs).
Use a separate private configuration for any existing local model server; this image
does not install or expose an LLM.

## Persistent state and migration

The image sets HOME to /home/betterwright and BETTERWRIGHT_HOME to
/home/betterwright/.betterwright. The Compose named volume persists the
entire home, so Chromium profile data (cookies, local storage), user settings,
and local key material survive recreation. The immutable browser is built at
/opt/betterchromium, separate from the volume, so it actually updates.

An existing container with a different HOME, profile path, or mount must be
inspected before migration; do not assume paths. Stop work, gracefully close
sessions, inspect existing mount locations, and back up the entire old writable
home. Retain the old image/container until the new one has been verified.
Restore only the intended state to the new named volume; verify ownership
UID/GID 10000. Never copy browser data from untrusted sources. Protect backups,
which may contain cookies or secrets.

## Automatic updates

The GitHub workflow checks npm stable and the release asset that upstream
actually pins every hour. It verifies npm SHA-512 and checks that the
BetterChromium release asset's SHA-256 agrees with its published npm manifest.
The installer also verifies downloaded browser bytes. New unpinned,
incompatible releases are not installed. Weekly work detects base digest
changes and applicable Debian package upgrades. Manual builds are available.
Schedules on GitHub Actions may run late; inactive public repositories may have
scheduled workflows disabled. See [GitHub schedule documentation](https://docs.github.com/actions/using-workflows/events-that-trigger-workflows#schedule).

The image is built once, tested offline and against example.com, scanned for
known vulnerabilities and serialized. The publish job only receives a verified
image. The workflow rejects fixable HIGH and CRITICAL CVEs; the scan report
also records unfixed issues for review. A failed build, test, or scan leaves latest unchanged.
No scanner guarantees that a browser is free of vulnerabilities. The image
does not discard unfixed vulnerabilities from the report; some Debian issues
may have no vendor fix at build time. An explicit scoped compatibility
override updates the upstream optional ws 8.21.0 dependency to the patched
8.x line (8.23.0 or newer) for
[CVE-2026-140009](https://github.com/websockets/ws/security/advisories/GHSA-37g9-w4hg-h9qr).
The build verifies this override if the vulnerable dependency is declared.
The BetterWright package itself and its managed Chromium remain unmodified.

### Known vendor-unfixed security findings (2026-12-26)

The first integration-tested candidate used the current Debian 13 base and
upgraded system packages. Trivy reported these three CRITICAL entries with
no fixed Debian package version available:

- libmbedcrypto16 3.6.6-0.1~deb13u1: [CVE-2026-115490](https://security-tracker.debian.org/tracker/CVE-2026-115490) and [CVE-2026-116375](https://security-tracker.debian.org/tracker/CVE-2026-116375).
- libxml2 2.12.7+dfsg+really2.9.14-2.1+deb13u3: [CVE-2026-6653](https://security-tracker.debian.org/tracker/CVE-2026-6653).

The package dependency report traces libmbedcrypto16 to FFmpeg via librist4
and libavformat61. Removing FFmpeg would remove documented recording support.
libxml2 is also in the Mesa/LLVM and Playwright system dependency chain. We
retain the documented capabilities instead of silently removing or overriding
Debian's packages. Weekly checks detect vendor fixes and trigger a new tested
build. The full vulnerability-report artifact is the authority for each build;
these observations do not imply a vulnerability-free image. The default
offline network and no inbound ports reduce exposure, not the actual findings.


Watchtower can follow latest with its existing all-containers configuration;
no Watchtower labels are required. For graceful updates, configure the
existing Watchtower service globally with its documented --stop-timeout 60s
(or WATCHTOWER_TIMEOUT=60s). This gives BetterWright enough time to close
profiles before replacement. Watchtower needs Docker API compatibility; check
your installed version. Its upstream repository is archived, so its limitations
should be considered separately. The real Watchtower CI check only operates on
one disposable CI container.

Active browser processes and tabs are stopped during image replacement; this
cannot provide uninterrupted in-memory sessions. Persistent cookies and
profile/config files are kept, but sites may expire sessions independently.

## Backups and rollback

Before automatic updates, maintain regular encrypted, tested backups of the
named state volume on your own NAS. Shut down the service for a consistent
backup of Chromium databases. Do not run compose down -v. Record the current
working image digest with:

```sh
docker image inspect ghcr.io/bruvv/betterwright-docker:latest --format '{{join .RepoDigests "\\n"}}'
```

To roll back: stop the service and pause Watchtower updates for the duration
of troubleshooting. Point BETTERWRIGHT_IMAGE at a previously verified
immutable digest (or immutable revision tag), e.g.
ghcr.io/bruvv/betterwright-docker@sha256:<known-digest>. Back up the current
volume as well. If the browser has changed its profile schema, restore the
pre-update data backup to a separate volume; downgrading an already migrated
profile is not guaranteed. Then use docker compose pull and docker compose up
-d; repeat the smoke test before re-enabling updates. Keep the known-good
immutable reference instead of latest until the bad release is resolved.

### Concrete local backup and restore

Run from the Compose project directory. Make sure a Watchtower replacement
cannot begin while this backup is in progress. This example uses the default
named volume; inspect the real service configuration first if you changed it.

```sh
ACTIVE=$(docker compose ps -q betterwright)
PREVIOUS_IMAGE=$(docker inspect -f '{{.Image}}' "$ACTIVE")
docker image inspect "$PREVIOUS_IMAGE" --format '{{range .RepoDigests}}{{println .}}{{end}}'
docker compose stop betterwright
umask 077
BACKUP="betterwright-home-$(date +%Y%m%d-%H%M%S).tar"
docker run --rm --network none --read-only --user 10000:10000 \
  --mount type=volume,source=betterwright-home,target=/home/betterwright,readonly \
  --entrypoint tar "$PREVIOUS_IMAGE" -C /home/betterwright -cf - . > "$BACKUP"
tar -tf "$BACKUP" >/dev/null
docker compose start betterwright
```

Record the printed known-good registry digest alongside the encrypted backup.
The tar contains private browser data; do not upload it anywhere public.
Before restoring, stop BetterWright, pause the existing Watchtower service
temporarily, and pull that verified digest. Restore into a **new** volume,
leaving the current state intact:

```sh
# OLD_IMAGE must be set to your recorded immutable ghcr.io/...@sha256:... reference.
docker pull "$OLD_IMAGE"
RESTORE_VOLUME="betterwright-home-restore-$(date +%Y%m%d-%H%M%S)"
docker volume create "$RESTORE_VOLUME"
docker run --rm -i --network none --read-only --user 10000:10000 \
  --mount "type=volume,source=$RESTORE_VOLUME,target=/home/betterwright" \
  --entrypoint tar "$OLD_IMAGE" -C /home/betterwright -xpf - < "$BACKUP"
```

Edit your local Compose volume name to the printed restore volume
and BETTERWRIGHT_IMAGE to your verified immutable digest. Run
docker compose config, then docker compose up -d and the offline smoke test.
Inspect your existing browser state before resuming Watchtower. Keep the
original data volume and backup until you know the rollback is good.

Tags: latest tracks the last successful release; the bare BetterWright
version tracks its most recent successful system rebuild; the full version
plus image ID prefix identifies an exact published rebuild. Pin the GHCR
digest for the most reliable rollback.

## Troubleshooting and security

```sh
docker compose exec -T betterwright id
docker compose exec -T betterwright unshare -Ur true
docker compose exec -T betterwright betterwright --version
docker compose logs --tail=80 betterwright
```

If unshare fails, check host user namespaces and the official seccomp profile.
Do not use privileged mode, SYS_ADMIN, seccomp:unconfined, or --no-sandbox.
The CI verifies Chromium has a nested PID namespace and additional renderer
seccomp filters, beyond Docker's own restrictions. The application is intended
for authorized ordinary local browser use only. Protect all local credentials,
profiles, and backups; never publish the persistent volume.

The CI Watchtower/rollback test is synthetic and isolated. The first release
has no older package; its test uses two distinct image configurations of the
same upstream build. Later releases test the previous published image against
the new candidate.

## Upstream

- https://github.com/BetterWright/betterwright
- https://github.com/BetterWright/betterwright/blob/main/docs/chromium-fork.md
- https://github.com/BetterWright/betterwright/blob/main/docs/sessions.md
- https://playwright.dev/docs/docker
- https://containrrr.dev/watchtower/arguments/
