# sccache: Server Setup Guide

`sccache` supports several remote backends; the most useful for a
self-hosted Armbian build farm are **WebDAV** (lightweight nginx) and
**S3-compatible** (Garage / MinIO / Cloudflare R2 / AWS S3). Set the
relevant `SCCACHE_*` env vars on the build host — sccache's
`docs/Configuration.md` has the full list.

## WebDAV server (nginx)

sccache speaks the full WebDAV verb set, including `PROPFIND` on the
cache root at startup. The stock `ngx_http_dav_module` ships only
`PUT/DELETE/MKCOL/COPY/MOVE` — without `ngx_http_dav_ext_module`
(PROPFIND/OPTIONS) sccache takes the server for read-only, sends no PUT
and the cache stays empty; the extension then warns that the backend
probe failed and uses the local disk. Verify with `tail -f /var/log/nginx/access.log` and check for `PROPFIND
… 405`.

1. Install nginx with full WebDAV support:

   ```bash
   apt install nginx libnginx-mod-http-dav-ext avahi-daemon avahi-utils
   ```

   The `libnginx-mod-http-dav-ext` package is in Ubuntu universe /
   Debian main and loads automatically — no module enable step needed.

2. Copy `extensions/sccache/misc/nginx/sccache-webdav.conf` to
   `/etc/nginx/sites-available/sccache-webdav`, then enable and prepare
   storage (paths from the top of the build tree):

   ```bash
   cp extensions/sccache/misc/nginx/sccache-webdav.conf /etc/nginx/sites-available/sccache-webdav
   ln -s /etc/nginx/sites-available/sccache-webdav /etc/nginx/sites-enabled/
   mkdir -p /var/cache/sccache-webdav/sccache
   chown -R www-data:www-data /var/cache/sccache-webdav
   systemctl reload nginx
   ```

3. Verify both directions:

   ```bash
   # PUT (write)
   curl -X PUT --data-binary @/etc/hostname http://localhost:8089/sccache/test
   # GET (read)
   curl http://localhost:8089/sccache/test
   # PROPFIND — must NOT return 405
   curl -X PROPFIND -H 'Depth: 0' http://localhost:8089/sccache/
   ```

   **WARNING:** The sample nginx site listens on plain HTTP and has no
   authentication. Use ONLY in a fully trusted private network. For
   auth, add `auth_basic` directives. For confidentiality, front nginx
   with a TLS-terminating reverse proxy and point sccache at the
   resulting `https://...` endpoint (sccache's WebDAV client accepts
   both `http://` and `https://`).

4. Point the build host at the endpoint:

   ```bash
   ./compile.sh ENABLE_EXTENSIONS=sccache \
                SCCACHE_WEBDAV_ENDPOINT="http://<server>:8089/sccache/" \
                BOARD=... BRANCH=... RELEASE=...
   ```

### Sharing a WebDAV location with ccache-remote

If the same nginx box already serves `ccache` over WebDAV, sccache can
share the location URL — they hash differently and won't collide. Just
make sure the location's `dav_methods` line includes `MKCOL COPY MOVE`
and that `dav_ext_methods PROPFIND OPTIONS` is set; the older
ccache-only config did not need either.

## S3-compatible server (Garage / MinIO / R2)

`sccache` speaks the AWS S3 protocol. Any S3-compatible store works
identically — just point `SCCACHE_ENDPOINT` at it. Self-hosted Garage
is a good fit (single-node, low-RAM, Rust); MinIO is heavier but better
known.

```bash
AWS_ACCESS_KEY_ID="GK..." \
AWS_SECRET_ACCESS_KEY="..." \
./compile.sh ENABLE_EXTENSIONS=sccache \
             SCCACHE_BUCKET="sccache" \
             SCCACHE_ENDPOINT="http://<server>:3900" \
             SCCACHE_REGION="garage" \
             BOARD=... BRANCH=... RELEASE=...
```

The key pair stays in the environment: `compile.sh` arguments are
repeated in the build log.

Without `SCCACHE_S3_USE_SSL`, the scheme in `SCCACHE_ENDPOINT` (`http://`
or `https://`) decides whether TLS is used, and an endpoint without one
(e.g. `SCCACHE_ENDPOINT=server:3900`) is plain HTTP.
`SCCACHE_S3_USE_SSL=true` or `false` sets the scheme whatever the
endpoint says.
For Cloudflare R2 set `SCCACHE_REGION=auto` and an R2 access key pair;
for AWS S3 set the real region and use IAM credentials.

A Docker build does not see `~/.aws`. For an `AWS_PROFILE` there, set
`AWS_SHARED_CREDENTIALS_FILE` and `AWS_CONFIG_FILE` to the host files:
the extension mounts the files that its variables name.

`SCCACHE_S3_KEY_PREFIX="armbian/"` namespaces objects when sharing a
bucket with other projects.

## Redis-compatible server (KvRocks / Tendis / Dragonfly / Redis)

`sccache` speaks the RESP wire protocol. Plain Redis works but is
in-memory only; for a compile cache (mostly write-once, terabyte-scale
key space) prefer a **disk-resident RESP** store so the working set
isn't capped by RAM:

- **Apache KvRocks** (Apache 2.0, RocksDB backend) — the canonical fit.
  No official .deb; deploy via `docker run apache/kvrocks:<ver>` under
  a systemd wrapper or build from source.
- **Tendis** (Tencent, BSD-3, RocksDB) — production-tested at Tencent,
  smaller external community.
- **Dragonfly** (BSL/AGPL) — RAM-first with optional SSD tiered
  storage; ships .deb on GitHub releases but isn't truly disk-resident
  by default.

Point sccache at the server:

```bash
SCCACHE_REDIS_PASSWORD="<password>" \
./compile.sh ENABLE_EXTENSIONS=sccache \
             SCCACHE_REDIS_ENDPOINT="redis://<server>:6666" \
             BOARD=... BRANCH=... RELEASE=...
```

The password stays in the environment, off the command line and out of
the URL; unauthenticated LAN deployments drop it, and a user name goes
in `SCCACHE_REDIS_USERNAME`. A cluster takes a comma-separated
`SCCACHE_REDIS_CLUSTER_ENDPOINTS` instead. The older `SCCACHE_REDIS`
(credentials inside its URL) is deprecated upstream and ignores
`SCCACHE_REDIS_PASSWORD`.

`redis://` sends the password unencrypted. Outside a fully trusted
network use `rediss://` (Redis over TLS, see sccache's
`docs/Redis.md`).

`SCCACHE_REDIS_KEY_PREFIX="armbian/"` namespaces keys when sharing a
KvRocks instance with other tools. `SCCACHE_REDIS_TTL=<seconds>` adds
expiry on writes (useful for capping disk growth without a separate
eviction job — KvRocks honours TTL via RocksDB compaction).

**KvRocks quirks worth knowing:**
- RocksDB sizes in `kvrocks.conf` are **MB, not bytes**
  (`rocksdb.block_cache_size 256` = 256 MiB). Bytes values fail with
  `out of numeric range`.
- `DBSIZE` returns `0` until the first lazy scan; use `KEYS '*'` to
  see what was actually written.

## GitHub Actions cache (CI runners)

With `SCCACHE_GHA_ENABLED=on` sccache uses the GitHub Actions cache of
the repository. It needs `ACTIONS_RESULTS_URL` and
`ACTIONS_RUNTIME_TOKEN`, which GitHub gives only to actions, so a step
of the workflow has to export them; the extension passes them on:

```yaml
- uses: actions/checkout@v7
- uses: actions/github-script@v9
  with:
    script: |
      for (const name of ['ACTIONS_RESULTS_URL', 'ACTIONS_RUNTIME_TOKEN', 'ACTIONS_CACHE_SERVICE_V2'])
        core.exportVariable(name, process.env[name] || '');
- run: ./compile.sh kernel BOARD=helios64 BRANCH=edge KERNEL_GIT=shallow ENABLE_EXTENSIONS=sccache
  env:
    SCCACHE_GHA_ENABLED: "on"
```

The `ccache` extension can use the same cache through `actions/cache`,
which saves the whole cache directory as one entry:

```yaml
- uses: actions/checkout@v7
- uses: actions/cache@v6
  with:
    path: cache/ccache
    key: ccache-helios64-edge-${{ github.run_id }}
    restore-keys: ccache-helios64-edge-
- run: ./compile.sh kernel BOARD=helios64 BRANCH=edge KERNEL_GIT=shallow ENABLE_EXTENSIONS=ccache PRIVATE_CCACHE=yes
# The build in Docker writes as root; actions/cache reads as the user of the runner.
- run: sudo chown -R "$(id -u):$(id -g)" cache/ccache
```

A package that Armbian has already published is downloaded, not
compiled; `ARTIFACT_IGNORE_CACHE=yes` builds it anyway.

**For a kernel take ccache.** One run of each on `ubuntu-latest` (4
cores), helios64 edge 7.3, 14.6k compiles; the speed of the runners
varies, so compare within a row:

| | empty cache | full cache |
|---|---|---|
| sccache | 4674 s | 2440 s, 87 % hits |
| ccache with `actions/cache` | 7714 s | 533 s, 99 % hits |

sccache makes a cache entry of every object, and GitHub takes 200 new
entries a minute per repository: 1832 of the 14633 objects were not
stored in the first build. U-Boot gains nothing from sccache there, 51 s
and 48 s; with ccache it took 54 s and 11 s.

Mind GitHub's 10 GiB free per-repo cap and the metered billing for
overage after late 2025. The ccache directory of this kernel takes
2.2 GB in every run that saves it.

## Local disk in front of a server

A chain puts the build host's disk in front of the server. Hits come
from the disk first, a miss is written to every level, and a hit on
the server is copied to the disk in the background:

```bash
./compile.sh ENABLE_EXTENSIONS=sccache \
             SCCACHE_MULTILEVEL_CHAIN=disk,webdav \
             SCCACHE_WEBDAV_ENDPOINT="http://<server>:8089/sccache/" \
             BOARD=... BRANCH=... RELEASE=...
```

The disk level is `${SRC}/cache/sccache` (or `SCCACHE_DIR` /
`COMPILE_CACHE_DIR`), sized by `SCCACHE_CACHE_SIZE` /
`COMPILE_CACHE_SIZE`. It is locked against a second build on the same
host, so such builds run one at a time; a remote-only backend lets them
run in parallel. When the server fails the backend probe, the build
uses the disk alone. The probe writes to the store and does not wait for
a level set read-only by `SCCACHE_<BACKEND>_RW_MODE=READ_ONLY`
(`SCCACHE_LOCAL_RW_MODE` for the disk; GCS is read-only by default). A
read-only server without a chain fails the probe, and so does a store
set read-only in `SCCACHE_CONF`: set `COMPILE_CACHE_SKIP_PROBE=yes` for
one. See sccache's `docs/MultiLevel.md` for the other levels and write
policies.

## DNS-SD discovery

With `SCCACHE_DISCOVERY=yes` and no server configured, the extension
looks for one announced on the local network as `_sccache._tcp` (the
build host needs `avahi-utils`).

**WARNING:** whoever can announce a service on the network can supply
the compiled objects of your build. Use discovery ONLY in a fully
trusted private network.

Announce a server with a `type` and the TXT records of its backend:

```bash
avahi-publish-service sccache-webdav _sccache._tcp 8089 type=webdav path=/sccache/
avahi-publish-service sccache-s3     _sccache._tcp 3900 type=s3 bucket=sccache region=garage
avahi-publish-service sccache-redis  _sccache._tcp 6666 type=redis password=<password>
```

- With `SCCACHE_MULTILEVEL_CHAIN` set, every `redis`, `s3` and `webdav`
  level it names is looked up: `SCCACHE_MULTILEVEL_CHAIN=disk,webdav`
  needs no endpoint.
- Without a chain, one server is used, in sccache's own order: S3 if
  `AWS_ACCESS_KEY_ID` or `AWS_PROFILE` is set, then Redis, then WebDAV.
- S3 credentials are not announced; keep them in the environment.
  A Redis password in a TXT record is readable by the whole network.
- A backend variable you set, or `SCCACHE_CONF`, takes precedence:
  nothing is looked up. That includes a password or token, so it never
  goes to an announced server; a server that needs one has to be named.
  The exception is S3: an announced server gets the key ID, and a
  session token if one is set, from `AWS_*`, so use a key pair made for
  that server.
- In a build without Docker, sccache's default config file
  (`~/.config/sccache/config`) also stops the lookup.
- Announced servers are used by IPv4 address over plain `http://` or
  `redis://`. Of several servers of one type, one is taken.
- An S3 announcement without `bucket=` and a WebDAV `path=` without a
  leading `/` are ignored with a warning.

## Settings

| Variable | Default | Meaning |
|---|---|---|
| `SCCACHE_DIR`, else `COMPILE_CACHE_DIR` | `${SRC}/cache/sccache` | Directory of the local disk cache, an absolute path. One build at a time uses it, a second one waits. |
| `SCCACHE_CACHE_SIZE`, else `COMPILE_CACHE_SIZE` | `5G` | Size limit of the local disk cache. |
| `COMPILE_CACHE_SKIP_PROBE` or `SCCACHE_SKIP_PROBE` | | `yes`: no test compile before the build, and no fallback to the local disk when it is down. |
| `SCCACHE_DISCOVERY` | | `yes`: look for a server on the local network, see above. |
| `SHOW_COMPILE_CACHE` | | `yes`: statistics in the build log, see below. |
| `SCCACHE_VERSION` | set in `sccache.sh` | sccache release to download, without the `v`. |
| `SCCACHE_IDLE_TIMEOUT` | `0` | Seconds without a compile until the sccache server exits, `0` for never. |
| `SCCACHE_ERROR_LOG` | | Log file of the sccache server. For a build in Docker give an absolute path, not a symlink; the file is written on the host. |

Everything that starts with `SCCACHE_`, `AWS_`, `GOOGLE_`, `ACTIONS_`,
`AZURE_`, `ALIBABA_CLOUD_` or `TENCENTCLOUD_` is passed on to sccache, in
Docker too. `COMPILE_CACHE_*` and `SHOW_COMPILE_CACHE` do not reach a
build in Docker from the environment: give them as `compile.sh`
arguments or in a config file.

- In Docker, `localhost` in a server address set by a variable becomes
  `host.docker.internal`, the build host. Addresses in the `SCCACHE_CONF`
  file are not changed: use one that the container can reach.
- `SCCACHE_SERVER_UDS` is always replaced: each build runs its own
  sccache server.

## Verifying the cache is actually used

Build with `SHOW_COMPILE_CACHE=yes` (or `DEBUG=yes`) and read the
sccache statistics in the build log. `sccache --show-stats` after the
build does not show them: each build stops its own server at exit. The
statistics tell you whether the remote backend works:

- `Cache write errors: <N>` → the server did not take the writes.
  With nginx + WebDAV the usual cause is missing PROPFIND support; see
  step 1 above.
- A chain counts failed writes to the server in its own line, such as
  `L1 (webdav) write failures`.
- `err=` in the build's `Sccache result` line adds up failed reads,
  read timeouts and failed writes on all levels.
- `Cache hits / Cache misses` ratio rises on subsequent runs once the
  cache is warm.
