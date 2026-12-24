# http

An HTTP client and server for [Open Dylan](https://opendylan.org). Only the parser is
implemented so far. See [complete-plan.md](complete-plan.md).

| Directory | Library       | Purpose                                        |
|-----------|---------------|------------------------------------------------|
| `shared`  | `http-shared` | Code shared by the client and server           |
| `server`  | `http-server` | Server library                                 |
| `client`  | `http-client` | Client library                                 |
| `toml`    | `toml`        | TOML parser                                    |
| `app`     | `headlong`    | Command line server, configured by a TOML file |

## Building and testing

Open Dylan 2026.2 or later is required, and the `dev` branch of
[sockets](https://github.com/cgay/sockets) must be checked out in `../sockets`. Run these
commands in the top-level directory. The first installs dependencies; use it in place of
`deft update`.

```shell
tools/update.sh
deft build --all
deft build testworks-run
tools/run-tests.sh
```

To build the documentation, which needs Sphinx and the `furo` theme:

```shell
make -C doc html
```
