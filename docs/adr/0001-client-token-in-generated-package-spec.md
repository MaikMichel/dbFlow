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

## Amendment: the hash is read dynamically, not referenced (#58)

`rest_compile` does not reference `rest_compile_config` statically. It reads `c_client_token_hash` with dynamic PL/SQL (`execute immediate 'begin :h := rest_compile_config.c_client_token_hash; end;'`), so there is no compile-time dependency between the two. With a static reference, `rotate_client_token` recreates a spec that the running package depends on, and on Oracle 23ai Free 23.26.4 that ended the session with ORA-00600 [17285] instead of a usable error.

This changes the third reason under **Config table instead of a package spec**: a missing or invalid `rest_compile_config` no longer makes `rest_compile` invalid. Requests are still denied: when the spec is missing, invalid, or its hash is not 64 hex characters, the token check fails and the request gets 401. A package spec is still preferred to a table for the other two reasons.

Consequences:

- The ORA-04068 after a rotation, described above, probably no longer happens, as `rest_compile` keeps no state that depends on the spec. The docs keep the retry-once note, because a client loses nothing by retrying.
- A broken `rest_compile_config` shows up as 401 on every request, not as an invalid `rest_compile`. The readme's "Client token" section says how to recreate it (re-run the installer or `rotate_client_token`).
