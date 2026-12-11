# Client token: random secret, stored as a hash in a generated package spec

Every REST mode request must present the client token, in OAuth mode and token-only mode alike. The token is a random secret generated when rest_compile is installed: `STANDARD_HASH` over several `sys_guid()` values, `dbms_random.string` and the fractional `systimestamp`, because `DBMS_CRYPTO` is not available to workspace schemas on the public APEX instance. Only its SHA-256 hash is kept, as a constant in a generated package spec `rest_compile_config`, which the server compares against the hash of the presented token. The plain token is printed once at install. Re-running the installer keeps an existing spec. `rest_compile.rotate_client_token`, callable only from SQL and never over REST, recreates the spec with a new token.

## Considered Options

- **Token derived from schema/workspace names**: rejected, because anyone who knows those names can compute it, and it cannot be rotated.
- **`dbms_crypto.randombytes`**: rejected, because it is not granted on hosted APEX. The chosen inputs are not cryptographic randomness, but they cannot be reconstructed remotely.
- **Config table instead of a package spec**: rejected. A package spec needs no extra table, it is in place before the package that reads it, and a missing or invalid spec makes `rest_compile` invalid, so requests are denied rather than let through.
- **Client-generated token passed to the installer**: rejected, because it is impractical when installing through SQL Workshop.

## Consequences

- Rotating the token recreates `rest_compile_config`, which invalidates the state of `rest_compile` in pooled ORDS sessions. The first request per session after a rotation may fail with ORA-04068. The client does not retry automatically, and the docs tell the user to retry once.
- The token is required in both modes, so `REST_CLIENT_TOKEN` is a mandatory secret on the client side (`apply.env` with mode 600, or an environment variable, which takes precedence), and dbFlux has to expose it.
