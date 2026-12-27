# headlong

An HTTP client and server for [Dylan](https://opendylan.org). The client and server
libraries support HTTP/1.1, with and without TLS. The server also supports HTTP/2, but the client
doesn't yet. See [complete-plan.md](complete-plan.md).

| Directory | Library       | Purpose                                        |
|-----------|---------------|------------------------------------------------|
| `shared`  | `http-shared` | Code shared by the client and server           |
| `server`  | `http-server` | Server library                                 |
| `client`  | `http-client` | Client library                                 |
| `http2`   | `http2`       | The parts of HTTP/2 that the client will share with the server |
| `toml`    | `toml`        | TOML parser (will be moved to its own library) |
| `app`     | `headlong`    | Command line server, configured by a TOML file |

## The server program

To serve the files in a directory at <http://127.0.0.1:8080>:

```shell
_build/bin/headlong --root path/to/directory
```

With `--config` it gets everything from a file instead, such as [app/example.toml](app/example.toml).
The [documentation](doc/source/headlong.rst) describes what that may contain.

## Building and testing

Open Dylan 2026.2 or later is required, and OpenSSL with its headers. On Debian and Ubuntu that is
the `libssl-dev` package. On macOS, install it with Homebrew, and say where it is before building:

```shell
brew install openssl@3
export CPATH="$(brew --prefix openssl@3)/include"
export LIBRARY_PATH="$(brew --prefix openssl@3)/lib"
```

Run these commands in the top-level directory. The
first installs dependencies.

```shell
deft update
deft build --all
deft build testworks-run
tools/run-tests.sh
tools/test-headlong.py
```

The TOML project has [conformance tests](https://github.com/toml-lang/toml-test) for parsers. To
run them, given a copy:

```shell
deft build toml-decoder
tools/run-toml-test.py path/to/toml-test
```

To check the server with [h2spec](https://github.com/summerwind/h2spec), a conformance test for HTTP/2,
given that program:

```shell
tools/run-h2spec.py path/to/h2spec
```

To build the documentation, which needs Sphinx and the `furo` theme:

```shell
make -C doc html
```

`tools/check-docs.py` checks that every exported name is documented.

## Benchmarks

`benchmarks/run.py` measures the server, and needs Python 3 and a C compiler. Results are in
[benchmarks/results](benchmarks/results).

```shell
deft build http-benchmark-server
benchmarks/run.py
```
