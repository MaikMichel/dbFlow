# The test harness runs on a pre-built, paired set of images on GHCR

The Docker test harness doesn't install anything into Oracle at run time. A workflow in this repo (`test-images.yml`) builds three images together and publishes them to GHCR under one shared tag:

- **DB**: 23ai Free, with APEX, the ORDS schema and utPLSQL already installed
- **ORDS**: already configured against that DB
- **runner**: glibc-based, with bash ≥ 4, git, curl, jq, zip, `sqlplus` and SQLcl

The three are only ever used as a set. All versions are pinned in `tests/versions.env`, which the image build and `compose.yml` both read. Installing APEX cold takes about 11 minutes, and a job about 20–25 minutes. With the pre-built set a job takes about 5–8 minutes, which is what makes 8 matrix jobs per release PR, a nightly full matrix and a smoke run on every push affordable.

## Considered Options

- **Cold APEX install in every job** (official images plus `apex-latest.zip`): rejected, because it's about 20 minutes per job, and `apex-latest` makes results depend on the day of the run.
- **Pre-built DB+APEX only, ORDS configuring itself at startup**: rejected. It's simpler to build, but the ORDS install against the DB would run on every job, and the ORDS version and the DB's ORDS schema could drift apart.
- **`actions/cache` instead of a registry**: rejected, because the 10 GB per-repo limit can't hold multi-GB images.
- **`database/free` lite or `gvenzl` slim as the base**: rejected, because lite has no XML DB and slim removes parts APEX needs.

## Consequences

- The images are built for amd64 and arm64, so local runs on Apple Silicon aren't emulated. The arm64 half builds on a native arm64 runner, because the APEX install under emulation would take far too long.
- The images are rebuilt on `workflow_dispatch` and whenever `tests/versions.env` or an image Dockerfile changes on `develop`. They're tagged with their versions and `latest`, and the harness uses the pinned tag.
- Redistribution relies on the Oracle Free Use Terms: the licence text is in `/licenses/` in each image, an OCI label points to it, and `tests/README.md` carries the notice.
- The passwords baked into the images (`SYS`, `ORDS_PUBLIC_USER`, the APEX admin) are fixed test values kept in `versions.env` and documented as not secret. CI needs no external secrets.
