Using HTTP/2
============

The :doc:`http-server`, the :doc:`http-client` and the :doc:`headlong` program all
support HTTP/2. Handlers, and code that makes requests, are the same as for HTTP/1.1.
What there is to decide is whether to allow HTTP/2, and how to set a few limits.

Whether to use it
-----------------

The main difference is that many requests can be made at the same time on one connection.
With HTTP/1.1 each of them needs a connection of its own, or has to wait for the one
before.

It's a good choice, and allowing it is a good default, when:

* The clients are web browsers. They open only a few HTTP/1.1 connections to each server,
  so with a page that needs many files some of them have to wait.
* A client makes many requests to one server at the same time, and starting connections
  is slow because the server is far away, or there are so many that the number of
  connections matters.
* A client often closes responses before the end. With HTTP/2 the connection can still be
  used, but with HTTP/1.1 it usually has to be closed.

HTTP/1.1 is a better choice when:

* **Large bodies are sent over a connection with a long delay.** The client and server
  each accept only part of a body before the other side has to wait for a reply. For each
  body this starts at 128 KB for every round trip, and doubles while the application is
  waiting for more, up to 4 MB in the http-client library and 1 MB in the http-server
  library. So it takes several round trips until a transfer is fast. In a test in which a
  round trip took 50 milliseconds, HTTP/2 downloaded a body of 4 MB at about a quarter of
  the speed of HTTP/1.1, and one of 40 MB at about a third. This applies to what the
  http-client library downloads and to what is uploaded to the http-server library. What
  the server sends is limited by the client.
* **Very many small requests are made over a fast network**, for example between programs
  on the same computer. Sharing a connection takes more processor time. In a test with
  the client and server on one computer, HTTP/2 reached about half to two thirds as many
  requests per second as HTTP/1.1.
* Requests are made one at a time. HTTP/2 works, but there is nothing to gain from it.

HTTP/2 is available only with TLS. A server that gets its requests from a proxy without
TLS uses HTTP/1.1, but the proxy can still use HTTP/2 with the clients.

In a server
-----------

When a connection starts, the client says which protocols it knows, and the server
chooses one of them. So clients that know only HTTP/1.1 can use the same port.

The headlong program allows HTTP/2 for every listener that has a certificate. To turn it
off, use this in the configuration file:

.. code-block:: toml

   [server]
   http2 = false

In a program that uses the http-server library, the context for TLS decides. HTTP/2 is
allowed only if ``"h2"`` is in its protocols, which by default it isn't:

.. code-block:: dylan

   let context = make(<tls-server-context>,
                      certificate-file: "cert.pem", key-file: "key.pem",
                      protocols: #("h2", "http/1.1"));
   let listener = make(<tls-listener>, address: "0.0.0.0:443", context: context);
   let server = make(<http-server>, listeners: list(listener));

Keep ``"http/1.1"`` in the list, for clients that don't know HTTP/2.

Handlers don't need any changes. They may be called for several requests from one
connection at the same time, in different threads, just as for requests from different
connections.

Limits
~~~~~~

* ``workers`` is the setting that matters most. Requests from one connection use no more
  than a quarter of the workers at once, and the others wait. With the default of 100
  that is 25 requests. If there are fewer than 8 workers it is only one, which takes away
  most of the advantage of HTTP/2.
* The limit on connections, ``max-connections`` in the configuration file and
  ``maximum-connections:`` in a program, doesn't limit requests. Each HTTP/2 connection
  may have 100 open requests.
* The other limits and timeouts apply to each request or connection as they do for
  HTTP/1.1. The idle timeout starts when a connection has no requests.

.. _http2-direct:

Handling requests directly
~~~~~~~~~~~~~~~~~~~~~~~~~~

Normally one thread reads requests from a connection, and gives each to a worker. For a
very small response that takes longer than the work itself. With ``http2-direct = true``
in ``[server]``, or ``http2-direct?: #t`` for :class:`<http-server>`, the thread that
reads may handle a request itself, if the connection has no other requests and this one
has no body.

Use it if every handler is fast, for example if it uses only what is in memory or serves
small files from a local disk. In a test with very small responses the server used 12 to
37 percent less processor time, and handled up to 19 percent more requests per second.

Don't use it if any handler may be slow, for example because it uses a database, another
server, files on a network, or a lot of processor time. Until that handler has finished,
the server doesn't read anything else from the same connection, so all the client's later
requests wait. Clients that are slow to receive a response aren't a problem.

It's off by default. If you aren't sure, leave it off.

In a client
-----------

HTTP/2 is used for any ``https`` URL if the server allows it. To get the most from it:

* Use the same client for all requests, because each has its own connections. The
  functions use a shared client unless they are given another, so usually there is
  nothing to do.
* Make requests at the same time by using several threads. They share a connection, and
  another is opened only when the server doesn't allow more requests on it.

  .. code-block:: dylan

     let threads = map(method (url)
                         make(<thread>,
                              function: method ()
                                          process-response(http-get(url));
                                        end)
                       end,
                       urls);
     do(join-thread, threads);

  If a client hasn't used a server before, it doesn't know yet whether that allows
  HTTP/2, so requests that start at the same time may each open a connection. To avoid
  that, make one request first.

* If you need only the start of a large response, use :macro:`with-http-response` and
  leave it early. The server is told not to send the rest.

A client with a context of its own uses HTTP/2 only if ``"h2"`` is in the protocols of
that context. So this makes a client that uses only HTTP/1.1, for example for large
downloads from a server that is far away:

.. code-block:: dylan

   let context = make(<tls-client-context>, protocols: #("http/1.1"));
   let client = make(<http-client>, tls-context: context);
   http-get("https://example.com/large", client: client);

And this is for a client that needs a context for some other reason, but should use
HTTP/2:

.. code-block:: dylan

   let context = make(<tls-client-context>,
                      certificate-authorities: "authorities.pem",
                      protocols: #("h2", "http/1.1"));

Finding out which protocol is used
----------------------------------

The access log of a server has ``HTTP/2.0`` for requests that used HTTP/2. With ``curl``,
this shows ``2`` if the server allows it:

.. code-block:: shell

   curl --http2 -s -o /dev/null -w '%{http_version}\n' https://example.com/

What isn't supported
--------------------

* HTTP/2 without TLS.
* Server push. The client tells servers not to use it, and most browsers no longer
  support it.
* Priorities. The server ignores what clients say about which responses are more
  important.
* Choosing the size of the flow control windows, which are what limits large bodies as
  described above.

The :doc:`http2` has the parts that the client and server share. Applications don't
usually need it.
