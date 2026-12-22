#!/usr/bin/env bash
# Serves or builds the docs in the mkdocs-material image (./mkdocs.sh serve
# -a 0.0.0.0:8000, ./mkdocs.sh build --strict). CI (.github/workflows/docs.yml)
# installs the same version with pip, without Docker: ./mkdocs.sh --pip-install
MKDOCS_MATERIAL_VERSION=9.7.7

if [[ ${1:-} == "--pip-install" ]]; then
  exec pip install "mkdocs-material==${MKDOCS_MATERIAL_VERSION}"
fi

MSYS_NO_PATHCONV=1 docker run --rm -it -p 8000:8000 -v "${PWD}":/docs "squidfunk/mkdocs-material:${MKDOCS_MATERIAL_VERSION}" "$@"
