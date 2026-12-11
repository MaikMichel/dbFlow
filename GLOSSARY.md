# dbFlow

dbFlow builds and deploys Oracle/APEX projects from a git repository, consumed as a git submodule (`.dbFlow/`) by those projects.

## REST deployment

**REST mode**:
The connection mode where dbFlow deploys through the rest_compile ORDS module over HTTPS instead of a SQL*Net connection. Only available for SINGLE projects.
_Avoid_: REST connection, ORDS mode

**OAuth mode**:
A REST mode installation where every request needs an OAuth bearer token (client credentials) and the client token.
_Avoid_: secured mode

**Token-only mode**:
A REST mode installation where the client token is the only credential; meant for hosted APEX where OAuth set-up is impractical.
_Avoid_: no-OAuth mode, insecure mode

**Client token**:
The random secret, created when rest_compile is installed, that every REST request must present in both OAuth mode and token-only mode. It is not derived from schema or workspace names.
_Avoid_: dbflow token, API key
