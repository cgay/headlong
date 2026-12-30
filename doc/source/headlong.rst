headlong app
============

A command line HTTP server for files, which can be configured by a TOML file.

.. code-block:: shell

   headlong --root /var/www
   headlong --config server.toml

Command Line
------------

``--config``, ``-c`` *file*
  Get the configuration from this file.

``--check``
  Check the configuration, including whether the directories in it exist, and exit
  without starting the server. The exit status is 0 if it's valid.

``--root``, ``-r`` *directory*
  Serve the files in this directory, without a configuration file.

``--listen``, ``-l`` *host:port*
  The address on which to accept connections, when ``--root`` is used. This may be
  repeated. The default is ``127.0.0.1:8080``, which accepts connections only from the
  same computer. An IPv6 address must be in brackets, like ``[::1]:8080``.

``--version``
  Show the version and exit.

``--help``, ``-h``
  Show the options and exit.

The server runs until it gets a SIGINT, for example because of Ctrl-C, or a SIGTERM. Then
it lets requests that are being handled continue for up to 10 seconds. A second signal
ends it at once.

The exit status is 1 if there is a problem with the configuration or the server can't be
started, and 2 if the options are wrong. Messages are written to standard error.

Configuration File
------------------

This has every table, but not every key:

.. literalinclude:: ../../app/example.toml
   :language: toml

An unknown key is an error, as is a value of the wrong type. Messages about these start
with the name of the file, the line and the column. A relative path is relative to the
directory that has the configuration file.

``[server]``, which is optional:

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Key
     - Value
   * - ``workers``
     - The most threads to use for handling requests. The default is 100.
   * - ``http2``
     - Whether clients that use TLS may use HTTP/2. The default is ``true``.
       See :doc:`using-http2`.
   * - ``http2-direct``
     - Whether the threads that read HTTP/2 connections may handle requests, which makes
       small files faster. The other requests on a connection then have to wait if
       reading a file is slow, so don't use it for files on a network, for example. The
       default is ``false``. See :ref:`http2-direct`.
   * - ``log-level``
     - What to write to standard error: ``"trace"``, ``"debug"``, ``"info"``,
       ``"warning"`` or ``"error"``. The default is ``"info"``.
   * - ``access-log``
     - The path of a file to which to add a line for each request. The default is not to
       do that.
   * - ``access-log-format``
     - ``"combined"``, the default, or ``"common"``, which leaves out the referring page
       and the user agent.

``[limits]``, which is optional. The defaults, and how these work, are described with
:class:`<http-server>`, and ``<http-limits>`` in the :doc:`http-shared`:

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Key
     - Value
   * - ``max-connections``
     - How many connections may be open at once
   * - ``request-head-bytes``
     - The size of the start and header of a request, from 1024 to 65536
   * - ``request-body-bytes``
     - The size of the body of a request. There is no limit by default.
   * - ``idle-timeout-seconds``
     - How long to wait for another request
   * - ``head-timeout-seconds``
     - How long a client may take to send the header of a request
   * - ``body-timeout-seconds``
     - How long to wait for more of the body of a request
   * - ``response-timeout-seconds``
     - How long to wait for a client to receive part of a response

``[[listener]]``, of which there must be at least one:

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Key
     - Value
   * - ``address``
     - The address on which to accept connections, such as ``"127.0.0.1"``, or
       ``"0.0.0.0"`` for all of the computer's IPv4 addresses. Required.
   * - ``port``
     - The port number. Required.
   * - ``certificate``
     - The path of a file, in PEM format, that has a certificate followed by any
       intermediate certificates. If there is one, connections to this address must use
       TLS, for ``https`` URLs. The default is not to use TLS.
   * - ``key``
     - The path of a file, in PEM format, that has the private key of the certificate.
       Required with ``certificate``. It can't be protected by a password.

``[[host]]``, of which there must be at least one:

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Key
     - Value
   * - ``names``
     - An array of the host names in requests that this applies to. If it's left out,
       this applies to every name that no other host has. If there is no such host, those
       requests get a 404 response.
   * - ``certificate``, ``key``
     - The certificate for these names, and its key, if they aren't covered by the one in
       ``[[listener]]``. This is used for every listener that has a certificate.

``[[host.directory]]``, for the files of the ``[[host]]`` that it follows:

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - Key
     - Value
   * - ``url``
     - The first part of the path in the URLs of the files, such as ``"/"`` or
       ``"/static"``. Required. If more than one fits a request, the longest is used.
   * - ``path``
     - The directory that has the files. Required.
   * - ``index``
     - An array of names of files to look for if a URL is that of a directory. The
       default is ``["index.html"]``.
   * - ``listing``
     - Whether to show a list of the files in a directory that has no index file. The
       default is ``false``.
   * - ``hidden-files``
     - Whether to serve files whose names start with a dot. The default is ``false``.
   * - ``cache-control``
     - The value of the ``Cache-Control`` header field for every file. The default is not
       to have one.
