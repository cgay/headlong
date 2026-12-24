The overall goal of this project is to create a fully-featured HTTP client and server
library written in Dylan.

We'll work on this project in the /home/cgay/dylan/workspaces/http directory.

The project itself should be comprised of three libraries, all of which should support
the latest HTTP RFC specifications:

* http-client - a client that supports the Dylan streaming interface where appropriate,
  but also supports a lower-level interface to read data from the HTTP response without
  using streams. Put this in the "client" subdirectory.
* http-server - a server that support a _similar_ API to that provided by the
  https://github.com/dylan-lang/http repository.  It needn't copy that API slavishly, but
  rather get ideas from there.  Put this in the "server" subdirectory.
* http-shared - A library that contains any code shared between the client and server.
  Put this in the "shared" subdirectory.

In addition there should be a command-line application to run the HTTP server. It should
be configurable with ToML, which should itself be created in a "toml" directory. (Later
we'll separate it out into a different project.)  I haven't decided on a name for the
server app yet; if you have suggestions for a name that isn't used by another HTTP server
please let me know.  Even better if the name suggests "speed" in some way.

The libraries in the project should use https://github.com/cgay/sockets rather than the
sockets library in Open Dylan.

Project priorities:

* Our first priority will be throughput in requests handled per second.
* Our second priority will be simplicity of the API.

Stylistic preferences:

* Class slot names should generally use short names prefixed with `%`, like `%socket`
  because it reduces the verbosity of the code.  When it is necessary to export access to
  the slot, we will export a generic function that drops the `%` and adds the class name
  as a prefix.  For example, if the `<http-server>` class has a `%socket` slot that we
  want to export we will call it `http-server-socket`.
* Any name exported from one of the libraries should be documented (using Sphinx) unless
  it is exported solely for use by the test suite (which should be noted in a comment).
* Tests should be organized by file. If there is a file named "x.dylan" then tests
  specifically related to that file should be named "x-tests.dylan", in the same
  directory as "x.dylan".
