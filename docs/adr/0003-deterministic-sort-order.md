# Byte-order collation for a deterministic deployment order

dbFlow derives the order of the files it builds and deploys from `sort`, and `sort` follows the locale. The scripts used to force `LANG=de_DE.utf8`, which sorts differently from `C` and silently falls back to `C` wherever that locale is not installed (macOS, most containers), so the deployment order depended on the machine. dbFlow now always sets `LC_COLLATE=C`, and keeps the user's `LANG` when it is set, falling back to `C.UTF-8` otherwise. `LC_ALL` overrides every `LC_*` variable, so dbFlow unsets it; its value is used as `LANG` only when `LANG` is not set.

## Considered Options

- **Keep `de_DE.utf8`**: rejected, because the order stays machine-dependent and the locale is missing on most CI images.
- **Fall back to `C.UTF-8` without fixing the collation**: rejected, because the user's `LANG` would still decide the order.

## Consequences

- Projects built on Linux machines with `de_DE` installed may see a different file order once. The release notes have to say so.
