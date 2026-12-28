Architecture of the http-server library
=======================================

.. current-library:: http-server
.. current-module:: http-server

This describes the main classes in the :doc:`http-server`, how they relate to each
other, and what happens to a connection and a request. It's for people who work on the
library, or who want to know what it does with their handlers. The reference
documentation says how to use each class and function.

Names without a link are internal to the library, and may change.

Overview
--------

A program normally makes one :class:`<http-server>`. The server owns everything else::

   <http-server>  (is also the <router> for hosts that have no other)
    |
    |-- listeners           one socket and one acceptor thread for each address
    |-- <route-node> tree   the server's own routes
    |-- <virtual-host> ...  each has a <route-node> tree of its own
    |-- <connection> ...    one for each open connection
    |-- <worker-pool>       threads that call handlers
    |-- <worker-pool>       threads that read HTTP/2 connections
    |-- <poller>            one thread that waits for input on connections
    `-- <access-log>        optional, with one thread that writes it

A request goes through these steps:

1. An acceptor thread accepts a connection, makes a ``<connection>`` for it, and gives
   that to a worker.
2. The worker starts TLS if the listener uses it, and reads the head of a request.
3. The name of the host in the request determines the :class:`<router>`: a virtual host
   or the server itself.
4. The path and the method determine the route in that router, which has the handler.
5. The worker calls the handler with the :class:`<request>` and the :class:`<response>`,
   and then sends whatever part of the response hasn't been sent.
6. The worker looks for another request on the same connection. If none arrives soon, it
   gives the connection to the poller and is free to do something else.

With HTTP/2 steps 2 and 6 are different. See `HTTP/2 connections`_.

Classes
-------

These are the subclass relationships. The arrows point to the superclass::

   <http-server>  ---->  <router>    <----  <virtual-host>
   <connection>   ---->  <exchange>  <----  <http2-exchange>
   <static-files> ---->  <resource>  <----  classes in applications
   <response>     ---->  <stream>

.. list-table::
   :header-rows: 1
   :widths: 24 76

   * - Class
     - Purpose
   * - :class:`<http-server>`
     - The settings, listeners, threads and open connections of a server, and its state:
       new, running, stopping or stopped
   * - :class:`<tls-listener>`
     - An address together with the certificate and other settings for TLS. A listener
       without TLS is only a string.
   * - :class:`<router>`
     - A tree of routes, and a table of the routes that have names. Abstract.
   * - :class:`<virtual-host>`
     - The router for one or more host names
   * - ``<route-node>``
     - One level of a tree of routes. It has a child for each literal segment that may
       come next in the path, up to two more for path variables, and the routes for paths
       that end here.
   * - ``<route>``
     - The function to call for one request method, and the names of the path variables
   * - :class:`<resource>`
     - An object that handles requests, with a method for each request method that it
       supports. :class:`<static-files>` is one.
   * - ``<exchange>``
     - A request and the response to it, with what they share, such as the address of the
       client. Abstract.
   * - ``<connection>``
     - The socket of an open connection, and what it's doing. For HTTP/1.1 it's also the
       exchange.
   * - ``<http2-connection>``
     - What a ``<connection>`` needs in addition for HTTP/2
   * - ``<http2-exchange>``
     - A request and response on one HTTP/2 stream
   * - :class:`<request>`
     - What a handler can find out about a request
   * - :class:`<response>`
     - The status, header fields and body that a handler produces
   * - ``<worker-pool>``
     - A queue of work, and the threads that do it
   * - ``<poller>``
     - The connections that are waiting for input, and the thread that waits
   * - :class:`<access-log>`
     - Buffers for log entries, and the thread that writes them

Several classes that the server uses are in other libraries. The :doc:`http-shared` has
the parser for requests and :class:`<http-limits>`. The :doc:`http2` has
:class:`<http2-session>` and :class:`<http2-stream>`. The sockets and TLS are in the
``sockets`` and ``tls-sockets`` libraries.

.. _virtual-hosts:

Virtual hosts
-------------

There is **one server for all virtual hosts**, not one for each. A
:class:`<virtual-host>` has only routes, and a reference to the server that it belongs
to, which is there so that :func:`add-route` can check that the server hasn't been
started. It has no listeners, threads, connections, limits or log. All the hosts share
those of the server.

The server is itself a :class:`<router>`. The routes that are added to it make up the
default host, for all requests that aren't for one of the virtual hosts:

.. code-block:: dylan

   let server = make(<http-server>, listeners: #("0.0.0.0:80"));
   let blog = add-virtual-host(server, #("blog.example.com"));
   let shop = add-virtual-host(server, #("shop.example.com", "store.example.com"));

   add-route(blog, "/{path*}", blog-files);
   add-route(shop, "/{path*}", shop-files);
   add-route(server, "/", unknown-host);      // Every other name

The server has a table from names to virtual hosts. For each request it looks up the
name that :func:`request-host` returns. That comes from the ``Host`` field, from
``:authority`` in HTTP/2, or from the target of the request if that is a whole URL. The
port is ignored, and so is case. If the name isn't in the table, or there is none, the
router is the server.

Some consequences:

* The host is chosen for each request, not for each connection. Requests on the same
  connection may be for different hosts.
* Every virtual host is available on every listener. To have a host on only one address,
  use a second server in the same program.
* A virtual host doesn't fall back to the server's routes. If it has no route for a path
  the response is 404, even if the server has one.
* A server without any routes of its own responds to unknown hosts with 404.
* Names must match exactly. There are no wildcards.
* The names of routes, for :func:`route-url`, belong to one router. Two hosts can use the
  same name for different routes.

Certificates are separate from this. While TLS is starting, before there is a request,
the client says which name it wants, and the ``<tls-server-context>`` of the listener
chooses the certificate. Adding a virtual host doesn't add a certificate, so a program
with several certificates must also call ``add-server-name``. The :doc:`headlong`
program does that for each ``[[host]]`` with a certificate in its configuration file.
The server doesn't compare the two names.

Routes and handlers
-------------------

:func:`add-route` splits the path into segments and adds a ``<route>`` to the tree of
the router. To find a route, the server follows the path of the request down the tree.
At each level it tries a literal segment first, then a variable for one segment, and
then a variable for all that remain. If the first choice leads nowhere, it goes back and
tries the next.

By then a resource is no different from a function. When a :class:`<resource>` is added,
:func:`add-route` finds out which functions, such as :func:`respond-to-get`, have a
method for it, and adds a route for each.

Routes and virtual hosts can't be added once the server has been started. That is why
workers can read the trees and the table of hosts without a lock.

Threads
-------

.. list-table::
   :header-rows: 1
   :widths: 22 24 54

   * - Thread
     - How many
     - What it does
   * - Acceptor
     - One for each listener
     - Accepts connections, unless there are already ``maximum-connections:``
   * - Worker
     - Up to ``workers:``
     - Starts TLS, reads HTTP/1.1 requests, and calls handlers
   * - HTTP/2 reader
     - Up to 16
     - Reads what arrives on HTTP/2 connections. With ``http2-direct?:``, up to 8 of them
       may also call handlers.
   * - Poller
     - One
     - Waits for input on the connections that no other thread is reading
   * - Access log
     - One, if there is a log
     - Writes entries to the file, five times a second

Workers and readers are started when they are needed, and then remain until the server is
stopped. Both kinds are in a ``<worker-pool>``, of which the server has two.

.. _server-connections:

Connections
-----------

A ``<connection>`` is made when the acceptor accepts a socket, and is in the server's
table of connections until it's closed. The important rule for HTTP/1.1 is that **only
one thread uses a connection at a time**: a worker, or else the poller. So most of its
slots need no lock.

HTTP/1.1 connections
~~~~~~~~~~~~~~~~~~~~

A connection is in one of three phases:

* ``idle``: waiting for the first byte of a request.
* ``head``: part of the head has arrived.
* ``handling``: from the end of the head to the end of the response. The body of the
  request is received in this phase, when the handler asks for it.

It moves between a worker and the poller like this::

              accepted                   input, or time is up
                 |                 .---------------------------.
                 v                 v                           |
              .----------------------.                    .--------.
        .---->|        worker        |------------------->| poller |
        |     '----------------------'   nothing to do    '--------'
        |         |              |       (idle or head)
        '---------'              v
       next request            closed

A worker waits up to 10 milliseconds for input before it gives a connection to the
poller, because the next request often arrives sooner than that. It doesn't wait if
there is other work that no worker is free to do. Only the ``handling`` phase, and
starting TLS once the client has sent something, keep a worker busy the whole time. So
there can be many more connections than workers.

The poller uses ``epoll`` or ``kqueue``. It returns a connection to the workers when
there is input, or when the idle or head timeout has passed. After a timeout the worker
closes it, with a 408 response first if part of a request had arrived.

The ``<connection>`` is also the ``<exchange>``. It has one :class:`<request>` and one
:class:`<response>`, which are used again for each request, together with their buffers.
That is why a handler can't keep them after it returns.

HTTP/2 connections
~~~~~~~~~~~~~~~~~~

The client and server choose the protocol while TLS starts. If it's HTTP/2, the
``<connection>`` gets an ``<http2-connection>``, and works differently from then on::

   <connection>
    |-- socket
    `-- <http2-connection>
         |-- <http2-session>       frames, header compression and flow control
         `-- <http2-exchange> ...  one for each open request
              |-- <http2-stream>
              |-- <request>
              `-- <response>

There can be several requests at once, so reading is separate from handling. A thread
from the pool of readers reads whatever has arrived and gives each new request to a
worker. When there is nothing more to read, it gives the connection to the poller, even
if some of the requests are still being handled. When there is more input the connection
goes to a reader again.

Readers don't wait for a handler, and wait for a client only as briefly as workers do.
This matters because workers may be waiting for something that only a reader can
receive, such as part of a body, or permission from the client to send more.

A quarter of the workers, at most, handle requests from one connection. The others wait
in a queue that belongs to the ``<http2-connection>``. An ``<http2-exchange>`` is used
again for later requests on the same connection.

Handlers don't see any of this. The head of an HTTP/2 request is converted to the form
that it would have in HTTP/1.1 and goes through the same parser, and the
:class:`<request>` and :class:`<response>` classes are the same.

See :doc:`using-http2` for when to use HTTP/2, its limits, and
:ref:`handling requests directly <http2-direct>`, which is the exception to the rule that
readers don't call handlers. The :doc:`http2` describes sessions and streams.

Closing
~~~~~~~

Any connection is closed when the client closes it, when it has been idle for too long,
or when the server is stopping. With HTTP/2 the main other reason is an error in the
protocol itself. Most problems with a request affect only its stream.

An HTTP/1.1 connection is also closed when:

* the client asks for that in a request.
* a request is invalid, or part of it takes too long to arrive. The client gets an error
  response first, if possible.
* a handler fails after part of the response was sent. That is the only way to tell the
  client that the response isn't complete.
* the client takes too long to receive part of the response.
* the handler left so much of the request body unread that it isn't worth skipping.

Starting and stopping
---------------------

:func:`start-server` opens all the listeners, and then starts the poller, the access log
and the acceptors. If any of the listeners can't be opened, it closes the others.

:func:`stop-server` does these things in order:

1. Stop the acceptors and close the listeners.
2. Close idle connections, and wait for the requests on others to finish.
3. After the timeout, shut down the connections that are left, so that the threads using
   them get errors and close them.
4. Stop both worker pools and the poller.
5. Write what remains of the access log.

Where to find things
--------------------

The files are in the ``server`` directory.

.. list-table::
   :header-rows: 1
   :widths: 30 70

   * - File
     - Contents
   * - ``library.dylan``
     - The modules, including every exported name
   * - ``server.dylan``
     - :class:`<http-server>`, starting, stopping, and accepting connections
   * - ``routes.dylan``
     - Routers, virtual hosts, and finding and calling handlers
   * - ``resources.dylan``
     - :class:`<resource>`
   * - ``connection.dylan``
     - ``<exchange>``, ``<connection>`` and the loop that serves HTTP/1.1 requests
   * - ``http2.dylan``
     - The same for HTTP/2
   * - ``request.dylan``, ``response.dylan``
     - :class:`<request>` and :class:`<response>`
   * - ``workers.dylan``
     - ``<worker-pool>``
   * - ``poller.dylan``
     - ``<poller>``, with its C code in ``poller-support.c``
   * - ``forms.dylan``, ``static-files.dylan``
     - Reading forms, and serving files
   * - ``access-log.dylan``, ``clock.dylan``
     - The access log, and the time and date
   * - ``errors.dylan``
     - Condition classes, and how errors are logged
