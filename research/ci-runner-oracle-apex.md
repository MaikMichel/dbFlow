# Can a GitHub runner host Oracle 23ai/26ai Free + ORDS + APEX?

Research for [#39](https://github.com/MaikMichel/dbFlow/issues/39) (parent map #36, blocks #45).
Researched 2026-12-11. Every number below comes from a primary source (vendor docs, registry
APIs, or public workflow runs), linked inline. Anything not verified first-hand is marked
**unverified**.

## Verdict

**Feasible on the standard `ubuntu-latest` runner, with conditions.**

1. Use the **full** (non-lite / non-slim) database image. APEX needs Oracle XML DB, and Oracle's
   `-lite` image does not include it.
2. Free disk space first (remove Android/.NET/Haskell toolchains). The documented guarantee is
   only 14 GB. In practice the root disk has more, but it varies between runs (see below).
3. Do **not** install APEX on every run. Bake a DB+APEX image once, push it to GHCR, and pull it
   in the test jobs.

Expected wall-clock time per job:

| Scenario | DB+ORDS+APEX ready after | Source |
| --- | --- | --- |
| Cold: pull Oracle images, install APEX with `apexins.sql` every run | **~15 min** (≈20–25 min whole job) | uc-local-apex-dev run, below |
| Cold, APEX installed by the ORDS container entrypoint (plus extra language) | **~24 min** | local-apex run, below |
| Warm: pull a pre-built DB+APEX image from GHCR | **~3 min** (pull 2m11s + DB open 35s) | OracleAPEX-ErrorShield run, below |
| Add-on: freeing disk space | 1.5–2.5 min | all three runs |

With a pre-built image, a matrix job of dbFlow tests should be about **5–8 min end to end**
(about 3 min environment, 2 min disk cleanup, plus the tests). The one-time image build takes about 20 min.

## 1. Runner capacity (ubuntu-latest, public repo)

From [GitHub-hosted runners reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners):

| Repo visibility | vCPU | RAM | SSD (documented) |
| --- | --- | --- | --- |
| **Public** (dbFlow) | 4 | 16 GB | 14 GB |
| Private | 2 | 8 GB | 14 GB |

**RAM headroom.** Oracle Database Free is capped at 2 GB RAM (SGA+PGA) and 2 CPU threads, with
12 GB of user data
([licensing restrictions, 26ai](https://docs.oracle.com/en/database/oracle/oracle-database/26/xeinw/licensing-restrictions.html)).
APEX needs SGA ≥ 1200 MB and PGA ≥ 300 MB
([APEX 24.2 installation requirements](https://docs.oracle.com/en/database/oracle/apex/24.2/htmig/apex-installation-requirements.html)),
so it fits inside the 2 GB cap. ORDS is a JVM, typically 1–2 GB (`JDK_JAVA_OPTIONS`, see the ORDS
image docs). DB + ORDS together use well under 16 GB. RAM is not a constraint. The ORDS image docs
warn that a low JVM memory setting can crash the container.

**Disk headroom.** The 14 GB in the docs is a guarantee, not what you actually get. What public runs logged:

- uc-local-apex-dev, 2026-12-11: `/dev/root 145G, 87G avail` before cleanup, and 117 GB after
  `jlumbroso/free-disk-space` freed 30 GiB (Android 11 GiB, .NET 6.2 GiB, runtimes 5.4 GiB,
  Haskell 3.6 GiB, Docker images 3.4 GiB)
  ([run 48749865884](https://github.com/United-Codes/uc-local-apex-dev/actions/runs/48749865884)).
- local-apex, 2026-10-21: `/dev/root 72G, 30G avail` *after* removing Android, .NET, and GHC
  ([run 39566484035](https://github.com/silas229/local-apex/actions/runs/39566484035)).

The disk varies between runner images. Budget for the 14 GB guarantee and always run a
cleanup step. Projects that hit the limit say so in their workflows: uc-local-apex-dev notes
*"Oracle Free image (~9 GB) + oradata after apexins (~6 GB) does not fit in the default 14 GB"*
([workflow](https://github.com/United-Codes/uc-local-apex-dev/blob/main/.github/workflows/test-clean-install.yml)).
Oracle asks for ≥ 13 GB of container storage for the full Free image
([database/free docs](https://container-registry.oracle.com/ords/ocr/ba/database/free)).

## 2. Images: size, contents, pull without login

Sizes are compressed (download) amd64 sizes. I read them from the registry manifests on
2026-12-11. Unpacked sizes on disk are much larger (see Oracle's 13 GB requirement above).

| Image | Compressed | Anonymous pull? | Notes |
| --- | --- | --- | --- |
| `container-registry.oracle.com/database/free:latest` (23.26.4.0) | 1.96–2.11 GB | **Yes** | Full feature set incl. XML DB. Registry page: *"No Podman registry secret is needed to pull the Free image."* |
| `container-registry.oracle.com/database/free:latest-lite` | 0.84–0.89 GB | Yes | **No XML DB → APEX cannot install** (Lite limitations list XML DB, MLE, Data Pump, …) |
| `container-registry.oracle.com/database/ords:latest` (26.3.2) | 0.70–0.73 GB | **Yes** | ORDS + SQLcl only. **APEX is not bundled** (see §3) |
| `container-registry.oracle.com/database/ords-developer` | n/a | No (auth required) | Deprecated since ORDS 24.4/25.1, being removed |
| `gvenzl/oracle-free:latest` (regular) | 1.20 GB | **Yes** (Docker Hub) | Removes Java/JVM, OLAP, XDK, etc.; keeps XML DB |
| `gvenzl/oracle-free:latest-faststart` | 1.68 GB | Yes | Pre-expanded datafiles → faster first start |
| `gvenzl/oracle-free:slim` | 0.85 GB | Yes | Removes Oracle Text, Spatial, MLE, `rdbms/xml` → **not recommended for APEX** (unverified whether APEX installs) |
| `gvenzl/oracle-free:full` / `full-faststart` | 2.24 / 2.77 GB | Yes | Everything |

How I checked anonymous access. I requested an anonymous bearer token from
`https://container-registry.oracle.com/auth?service=Oracle%20Registry&scope=repository:<repo>:pull`
without credentials. Listing tags and downloading blobs then returned HTTP 200 for `database/free`
and `database/ords`. `database/ords-developer` refused the same anonymous request. **No license click and no
`docker login` are needed** for `database/free` and `database/ords`. Both registry pages say the
images are under the
[Oracle Free Use Terms and Conditions (FUTC)](https://www.oracle.com/downloads/licenses/oracle-free-license.html).
Some public workflows still log in to the Oracle registry
([local-apex](https://github.com/silas229/local-apex/blob/main/.github/workflows/installation-smoke-test.yml)).
That is not required, and it would make forks fail because they don't get the secrets.

gvenzl flavor details:
[README](https://github.com/gvenzl/oci-oracle-free/blob/main/README.md),
[ImageDetails.md](https://github.com/gvenzl/oci-oracle-free/blob/main/ImageDetails.md),
sizes from the Docker Hub tag API (`hub.docker.com/v2/repositories/gvenzl/oracle-free/tags`).

Naming note: Oracle has renamed the product "Oracle AI Database 26ai Free". The image tags are
still `23.26.x`. Same product line as "23ai Free".

## 3. APEX: where it comes from and how long the install takes

**The current ORDS image does not contain APEX.** I listed the layers of `database/ords:26.3.2`:
`/opt/oracle/` holds only `ords/` and `sqlcl/`. Its `docker-entrypoint.sh` installs APEX on the
first start **only if** APEX files are mounted at `/opt/oracle/apex`. It checks
`apxsilentins.sql`, compares the APEX version in `DBA_REGISTRY` with the mounted files, and
installs or upgrades. Otherwise it serves ORDS without APEX
([ORDS image docs](https://container-registry.oracle.com/ords/ocr/ba/database/ords): the
`-v …:/opt/oracle/apex` volume is "Optional").

**APEX download needs no login.** `https://download.oracle.com/otn_software/apex/apex-latest.zip`
(also `apex_26.2.zip` and `apex_26.2_en.zip`) returns HTTP 200 without cookies. Sizes are 337 MB for all
languages and 267 MB for English only (APEX 26.2, current as of 2026-12). The
[APEX downloads page](https://www.oracle.com/tools/downloads/apex-downloads/) marks it as FUTC.
You can cache the zip with `actions/cache`. local-apex does this, keyed by SHA-256.

**Install time on a public ubuntu-latest runner (4 vCPU):**

- uc-local-apex-dev, APEX 26.2 into `database/free:23.26.4.0` with `apexins.sql`
  ([run 48749865884](https://github.com/United-Codes/uc-local-apex-dev/actions/runs/48749865884), docker leg):
  - Image pull (DB + ORDS): 1m30s (09:02:20 → 09:03:50)
  - DB ready after container start: **30 s** (Oracle's image has a prebuilt DB)
  - `apexins.sql` start → "Thank you for installing Oracle APEX 26.2.0": **~11 min**
    (Phase 1 ≈ 5.3 min, Phase 2 "Upgrade" 5.53 min, Phase 3 0.23 min)
  - ORDS ready right after
  - Whole `install.sh` step: 16 min. Whole job including tests: ~23 min.
  - The podman leg of the same run took 12m16s for install.sh. With rootless podman, switch to native
    overlay, or the first boot is about 2x slower (the workflow comments say ~28 vs ~15 min).
- local-apex, ORDS container installs APEX 26.2 (all languages, plus a German language step)
  ([run 39566484035](https://github.com/silas229/local-apex/actions/runs/39566484035)):
  `docker compose up --wait` took **24m27s**. Whole job: 26.7 min.
- OracleAPEX-ErrorShield: building the DB + APEX 26.1 + utPLSQL image took **19m31s**
  (stated in the
  [workflow header](https://github.com/Aftorres02/OracleAPEX-ErrorShield/blob/main/.github/workflows/build-ci-image.yml)).

Rule of thumb: **10–12 min for APEX alone, 15–25 min for the cold environment.** That is too slow
for every job of a matrix, and fine for a one-time image build.

## 4. Caching and pre-built image options

| Option | How | Cost per job | Caveats |
| --- | --- | --- | --- |
| A. Cache only the APEX zip | `actions/cache` on the zip | saves ~5–15 s download | Install still 10–12 min |
| B. Cache a `docker save` tarball | `actions/cache` | ~4–5 GB tarball | Repo cache limit is **10 GB** with LRU eviction ([docs](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching)). One APEX version fits, a matrix of versions does not. Restore and `docker load` is not faster than a GHCR pull. |
| **C. Pre-built image on GHCR (recommended)** | Separate `workflow_dispatch` job: start the DB without a volume → install APEX → `docker stop` → `docker commit` → push `ghcr.io/maikmichel/…:<db>-apex<ver>` | pull ~2 min + open ~35 s | Rebuild when the DB/APEX version changes |
| D. Self-hosted runner with a persistent DB | n/a | ~0 | Fork PRs on public repos need care. Out of scope for "standard runner" |

Proof for option C: OracleAPEX-ErrorShield's CI job pulls
`ghcr.io/aftorres02/oracle-apex-utplsql:26.1-utplsql3.2.3` (4.64 GB compressed, public,
anonymous pull works). "Pull and start the database image" took 2m11s and "Wait for the database
to be ready" took 35 s
([run 45489575737](https://github.com/Aftorres02/OracleAPEX-ErrorShield/actions/runs/45489575737)).
The build workflow documents what matters for `docker commit`. Oracle's `database/free` image
declares **no `VOLUME`**, so datafiles in the container layer are captured. Run the build
container **without** `-v`. A clean `docker stop` lets the DB reopen without recovery.

**Cost.** Per [GitHub Packages billing](https://docs.github.com/en/billing/concepts/product-billing/github-packages):
*"GitHub Packages usage is free for public packages"* and *"Container image storage and
bandwidth for the Container registry is currently free."* Actions minutes on standard runners are
free for public repos.

**Licensing of redistribution.** The DB image, the ORDS image, and APEX are all under the Oracle Free Use
Terms. Section "License Rights and Restrictions" allows you to *"(b) redistribute unmodified Programs
and Programs Documentation, under the terms of this License, provided that You do not charge
Your end users any additional fees"*. Conditions: include a copy of the license, keep the
proprietary notices, and comply with export law. A public GHCR image that layers an
unmodified APEX install onto an unmodified Oracle Free image is in line with this, and others already
do it publicly (ErrorShield, gvenzl's whole image line). Points to watch:

- Ship the FUTC text in the image. The Oracle base image already contains it. Also link it from the
  package description.
- Don't patch Oracle's files. Running the vendor installer is use, not modification. Editing
  APEX source is not allowed ("source code … may not be modified").
- Don't charge for it.
- I am not a lawyer. If you want certainty, ask Oracle. Option C with a private package avoids the question, but
  then forks cannot pull it.

## 5. Public projects doing Oracle (+APEX/ORDS) in GitHub Actions

| Project | What | Approach |
| --- | --- | --- |
| [United-Codes/uc-local-apex-dev](https://github.com/United-Codes/uc-local-apex-dev/blob/main/.github/workflows/test-clean-install.yml) | DB 23.26.4 + ORDS 26.3.1 + APEX 26.2, docker and podman matrix | Cold install every run, free-disk-space, ~20–24 min/job |
| [silas229/local-apex](https://github.com/silas229/local-apex/blob/main/.github/workflows/installation-smoke-test.yml) | DB + ORDS (APEX via ORDS entrypoint) + mailpit | Cold, caches APEX zip, ~27 min/job |
| [Aftorres02/OracleAPEX-ErrorShield](https://github.com/Aftorres02/OracleAPEX-ErrorShield/blob/main/.github/workflows/build-ci-image.yml) | DB + APEX 26.1 + utPLSQL | **Pre-built GHCR image**, CI job ~6.5 min total |
| [gvenzl/setup-oracle-free](https://github.com/marketplace/actions/setup-oracle-db-free) | DB only | Marketplace action. Used by utPLSQL, Quarkus, Spring Data, Hibernate Reactive, jOOQ, … ([list](https://github.com/gvenzl/oci-oracle-free#users-of-these-images)) |

## 6. Recommendation for dbFlow (#45)

1. `build-ci-image.yml` (manual or on version bump): `database/free:<23.26.x>` → `apexins.sql`
   for the APEX version(s) under test → `docker commit` → push
   `ghcr.io/maikmichel/dbflow-ci-db:<db>-apex<ver>`. One tag per APEX version if the matrix
   covers several. Each is about 4.5–5 GB compressed. GHCR has no 10 GB cap, unlike `actions/cache`.
2. Test jobs: free disk space → pull image (anonymous, public) → start DB → add
   `database/ords` only for jobs that really need HTTP/REST. dbFlow mostly needs SQLcl and the
   APEX PL/SQL APIs, not ORDS.
3. Keep `max-parallel` sensible. Each matrix leg is its own runner, so there is no resource contention between
   legs.
4. Fallback if GHCR is undesirable: a cold install (~15 min environment) is still workable for a
   nightly or `workflow_dispatch` job.

Open points (not verified here): whether `gvenzl/oracle-free` regular/slim accept `apexins.sql`
cleanly. Oracle's full image is proven by the runs above, so prefer it.
