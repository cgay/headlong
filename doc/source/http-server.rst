The http-server library
=======================

An HTTP server library.

.. current-library:: http-server
.. current-module:: http-server

.. code-block:: dylan

   define function hello
       (request :: <request>, response :: <response>, #key name :: <string>) => ()
     response-header(response, "Content-Type") := "text/plain";
     format(response, "Hello, %s!\n", name);
   end function;

   let server = make(<http-server>, listeners: #("127.0.0.1:8080"));
   add-route(server, "/hello/{name}", hello);
   add-route(server, "/{path*}", make(<static-files>, directory: "/var/www"));
   start-server(server);
   wait-for-server(server);

The constants for status codes, such as ``$status-not-found``, and functions for parsing
the values of header fields, are in the :doc:`http-shared`.

For how the library works inside, see :doc:`http-server-architecture`.

Servers
-------

.. class:: <http-server>
   :sealed:

   :superclasses: :class:`<router>`

   :keyword required listeners: A :drm:`<sequence>` of addresses on which to accept
     connections. Each is a string with a host and port, such as ``"127.0.0.1:8080"``,
     ``"0.0.0.0:80"`` or ``"[::1]:8080"``, or an instance of :class:`<tls-listener>`. If
     the port is 0 the operating system chooses one, which :func:`http-server-ports`
     returns.
   :keyword limits: An instance of ``<http-limits>``, from the :doc:`http-shared`. A request that
     exceeds a limit gets an error response.
   :keyword maximum-connections: The number of connections that may be open at once. Others wait
     until one is closed. The default is 1000.
   :keyword workers: The number of threads that handle requests, at most. They are
     started when they are needed. A request uses one from when all of its head has
     arrived until the end of the response, so slow handlers, large request bodies and
     clients that are slow to receive all keep workers busy. When none is free, requests
     wait. Idle connections don't use a worker. The default is 100.
   :keyword http2-direct?: Whether the threads that read HTTP/2 connections may call
     handlers. The default is :drm:`#f`, which means that they give every request to a
     worker. With :drm:`#t` they call the handler themselves if the connection has no
     other requests and the request has no body, which is faster if there is little to
     do. But if a handler is slow, for example because it waits for a database, the
     server doesn't notice anything else on the same connection until it has finished,
     including other requests. Up to 8 threads do this, in addition to the workers.
     Waiting for the client to receive a response isn't a problem. See
     :ref:`http2-direct`.
   :keyword idle-timeout: How long to keep a connection open when there is no request. The default
     is 60 seconds.
   :keyword head-timeout: How long the client may take to send the whole head of a
     request, once it has started. If it takes longer it gets a 408 response. This is
     also how long it may take to start TLS. The default is 30 seconds.
   :keyword body-timeout: How long to wait each time the handler needs more of the request body.
     The default is 30 seconds.
   :keyword response-timeout: How long to wait for the client to receive each part of a response,
     of up to 256 KB. The default is 30 seconds.
   :keyword access-log: An instance of :class:`<access-log>`, or :drm:`#f`, the default,
     not to log requests.
   :keyword log: An instance of ``<log>``, from the ``logging`` library in Open Dylan, to
     which to write messages about errors. The default is the value of ``*log*`` when the
     server is made, which normally writes to standard error.

   Timeouts are in seconds, and may be any positive :drm:`<real>`, or :drm:`#f` to wait forever.

   Signals :class:`<http-server-error>` if any of the arguments is invalid.

.. class:: <tls-listener>
   :sealed:

   An address on which a server accepts connections that use TLS, for ``https`` URLs.

   :keyword required address: A :drm:`<string>` with the host and port. The usual port
     is 443.
   :keyword required context: An instance of ``<tls-server-context>``, from the
     ``tls-sockets`` library, which has the certificate. Its ``protocols:`` should be
     ``#("h2", "http/1.1")``, or ``#("http/1.1")`` not to allow HTTP/2, which is also the
     case without ``protocols:``. For a server with several certificates, use
     ``add-server-name`` from the same library, and give all the contexts the same
     protocols.

   For example, to serve the same things with and without TLS:

   .. code-block:: dylan

      let context = make(<tls-server-context>,
                         certificate-file: "cert.pem", key-file: "key.pem",
                         protocols: #("h2", "http/1.1"));
      let secure = make(<tls-listener>, address: "0.0.0.0:443", context: context);
      let server = make(<http-server>, listeners: list(secure, "0.0.0.0:80"));

   The server doesn't close the context.

   Handlers work in the same way with HTTP/2, in which a client can send many requests at
   once on one connection. No more than a quarter of the workers handle requests from the
   same connection at any time, so that others get a turn. The rest of its requests wait.
   A connection may have 100 open requests, and is closed only when it has had none for
   as long as ``idle-timeout``. HTTP/2 is available only with TLS. See :doc:`using-http2`
   for when to use it.

.. function:: http-server-ports

   Returns the ports on which a server accepts connections.

   :signature: http-server-ports *server* => *ports*
   :parameter server: An instance of :class:`<http-server>` that has been started.
   :value ports: A :drm:`<sequence>` of integers, one for each listener, in the same order.

.. function:: start-server

   Starts accepting connections.

   :signature: start-server *server* => ()
   :parameter server: An instance of :class:`<http-server>`.

   When this returns, all the listeners are ready and requests are being handled in other threads.
   If any listener can't be used, for example because the port is in use, this signals an error and
   the server is not started. A server can be started only once.

.. function:: stop-server

   Stops a server, and waits until it has stopped.

   :signature: stop-server *server* #key *timeout* => ()
   :parameter server: An instance of :class:`<http-server>`.
   :parameter #key timeout: How long, in seconds, to let requests that are being handled continue.
     The default is 10. After that their connections are closed.

   Does nothing if the server has not been started. This must not be called by a handler, because
   it would wait for that handler to return.

.. function:: wait-for-server

   Waits until a server has been stopped, by a call to :func:`stop-server` in another thread.

   :signature: wait-for-server *server* => ()
   :parameter server: An instance of :class:`<http-server>`.

.. class:: <http-server-error>
   :sealed:

   Signalled when the library is used incorrectly, for example if a route is invalid or a response
   is changed after it has been sent.

   :superclasses: ``<http-error>``

Routes
------

A route says which handler to use for requests to some path. A handler is either a
function or a :class:`<resource>`.

The path of a route is made up of segments, each after a slash. A segment that is a name
in braces is a *path variable*:

============  ==================================================  ==================================
Segment       Matches                                             Value
============  ==================================================  ==================================
``{name}``    Any one segment that isn't empty                    A string
``{name?}``   The same, or nothing                                A string. Not passed if missing.
``{name*}``   Any number of segments, including none              A sequence of strings
``{name+}``   At least one segment                                A sequence of strings
============  ==================================================  ==================================

The last three are allowed only at the end. The value is passed to the handler as a
keyword argument, with any ``%`` escapes decoded. Escapes are decoded after the path is
split into segments, so a value can contain a slash.

A literal segment takes precedence over a variable, and the order in which routes are
added doesn't matter. For example, with routes for ``/user/{id}`` and ``/user/new``, a
request for ``/user/new`` always uses the second. If two routes with the same method
could never be told apart, adding the second is an error.

``/a`` and ``/a/`` are different paths, but ``/a/{b?}`` and ``/a/{b*}`` match both.

.. function:: add-route

   Adds a handler for requests to some path.

   :signature: add-route *router* *path* *handler* #key *methods* *name* => ()
   :parameter router: An instance of :class:`<router>`: a server that has not been
     started, or one of its virtual hosts.
   :parameter path: A :drm:`<byte-string>` that starts with a slash.
   :parameter handler: A :drm:`<function>` or a :class:`<resource>`. A function is called
     with a :class:`<request>`, a :class:`<response>`, and a keyword argument for each
     path variable. Its values are ignored.
   :parameter #key methods: A :drm:`<sequence>` of the request methods for which to use a
     function, as strings. The default is ``#("GET")``. Not allowed for a resource, which
     determines this itself.
   :parameter #key name: A :drm:`<byte-string>` with which to refer to the route in calls
     to :func:`route-url`.

   Signals :class:`<http-server-error>` if the path is invalid, there is already a route
   for the same path and method, or the handler doesn't accept the arguments.

   Some requests are answered without a handler:

   * If there is no route for the path, the response has status code 404. If there is one
     but not for the method, it has status code 405 and an ``Allow`` field.
   * A ``HEAD`` request is handled by the handler for ``GET`` if there isn't one for
     ``HEAD``. The server leaves out the body of the response.
   * An ``OPTIONS`` request gets a list of the methods in an ``Allow`` field, if there
     isn't a handler for ``OPTIONS``.
   * If the path has an invalid ``%`` escape, or a ``QUERY`` request has no
     ``Content-Type``, the response has status code 400.

   Handlers are called in many threads at the same time. If a handler signals an
   :drm:`<error>` that it doesn't handle, other than :class:`<http-status-error>`, a
   message is logged and the client gets a 500 response. If part of the response had
   already been sent the connection is closed instead.

.. function:: route-url

   Returns the path of a named route, for use in links and redirects.

   :signature: route-url *router* *name* #rest *variables* => *url*
   :parameter router: The :class:`<router>` that has the route.
   :parameter name: The name that was given to :func:`add-route`.
   :parameter #rest variables: The values of the path variables, as keyword arguments.
     Each must be a :drm:`<byte-string>` or an :drm:`<integer>` or, for a variable that
     matches several segments, a sequence of them.
   :value url: A :drm:`<byte-string>`. Characters are escaped where necessary.

   .. code-block:: dylan

      add-route(server, "/user/{id}/{page?}", show-user, name: "user");
      route-url(server, "user", id: 12);                // "/user/12"
      route-url(server, "user", id: 12, page: "a/b");   // "/user/12/a%2Fb"

.. class:: <router>
   :sealed:
   :abstract:

   Something to which routes can be added.

   :superclasses: :drm:`<object>`

.. class:: <virtual-host>
   :sealed:

   The routes for some of the host names that a server has.

   :superclasses: :class:`<router>`

.. function:: add-virtual-host

   Adds routes that are used only for some host names.

   :signature: add-virtual-host *server* *names* => *host*
   :parameter server: An instance of :class:`<http-server>` that has not been started.
   :parameter names: A :drm:`<sequence>` of strings, such as ``#("example.com",
     "www.example.com")``. Case is ignored, and the port must not be included.
   :value host: An instance of :class:`<virtual-host>`, which has no routes yet.

   A request to one of these hosts uses only the routes of the virtual host. All others
   use those of the server. See :ref:`virtual-hosts` for more about this.

Resources
---------

.. class:: <resource>
   :open:
   :abstract:

   An object that handles requests. Define a subclass, and a method on one of the
   functions below for each request method that it supports.

   :superclasses: :drm:`<object>`

   .. code-block:: dylan

      define class <counter> (<resource>)
        slot counter-value :: <integer> = 0;
      end class;

      define method respond-to-get
          (counter :: <counter>, request :: <request>, response :: <response>, #key) => ()
        format(response, "%d", counter.counter-value);
      end method;

      add-route(server, "/counter", make(<counter>));

   The same instance is used for every request, and in many threads at the same time.

.. generic-function:: respond-to-get
   :open:

   Handles a ``GET`` request.

   :signature: respond-to-get *resource* *request* *response* #key #all-keys => ()
   :parameter resource: An instance of :class:`<resource>`.
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter #key: The path variables.

.. generic-function:: respond-to-head
   :open:

   Handles a ``HEAD`` request.

   :signature: respond-to-head *resource* *request* *response* #key #all-keys => ()
   :parameter resource: An instance of :class:`<resource>`.
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter #key: The path variables.

   This is needed only if the response to ``GET`` without its body wouldn't be right, or
   would take too long to make.

.. generic-function:: respond-to-post
   :open:

   Handles a ``POST`` request.

   :signature: respond-to-post *resource* *request* *response* #key #all-keys => ()
   :parameter resource: An instance of :class:`<resource>`.
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter #key: The path variables.

.. generic-function:: respond-to-put
   :open:

   Handles a ``PUT`` request.

   :signature: respond-to-put *resource* *request* *response* #key #all-keys => ()
   :parameter resource: An instance of :class:`<resource>`.
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter #key: The path variables.

.. generic-function:: respond-to-patch
   :open:

   Handles a ``PATCH`` request.

   :signature: respond-to-patch *resource* *request* *response* #key #all-keys => ()
   :parameter resource: An instance of :class:`<resource>`.
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter #key: The path variables.

.. generic-function:: respond-to-delete
   :open:

   Handles a ``DELETE`` request.

   :signature: respond-to-delete *resource* *request* *response* #key #all-keys => ()
   :parameter resource: An instance of :class:`<resource>`.
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter #key: The path variables.

.. generic-function:: respond-to-query
   :open:

   Handles a ``QUERY`` request.

   :signature: respond-to-query *resource* *request* *response* #key #all-keys => ()
   :parameter resource: An instance of :class:`<resource>`.
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter #key: The path variables.

   The request always has a ``Content-Type`` field. The handler must reject a type that
   it doesn't support, or a body that doesn't match the type.

.. generic-function:: respond-to-options
   :open:

   Handles a ``OPTIONS`` request.

   :signature: respond-to-options *resource* *request* *response* #key #all-keys => ()
   :parameter resource: An instance of :class:`<resource>`.
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter #key: The path variables.

   This is needed only to do more than list the methods.

Requests
--------

.. class:: <request>
   :sealed:

   A request that is being handled.

   :superclasses: :drm:`<object>`

   An instance is valid only until the handler returns, because it is then reused for the next
   request on the same connection. Strings returned by the functions below remain valid.

.. function:: request-method

   Returns the method of a request.

   :signature: request-method *request* => *method*
   :parameter request: An instance of :class:`<request>`.
   :value method: A :drm:`<byte-string>`, such as ``"GET"``. It must not be modified.

.. function:: request-target

   Returns the target of a request, exactly as received.

   :signature: request-target *request* => *target*
   :parameter request: An instance of :class:`<request>`.
   :value target: A :drm:`<byte-string>`, such as ``"/search?q=dylan"``.

.. function:: request-path

   Returns the path in the target of a request.

   :signature: request-path *request* => *path*
   :parameter request: An instance of :class:`<request>`.
   :value path: A :drm:`<byte-string>`, such as ``"/search"``. Any ``%`` escapes have not been
     decoded.

.. function:: request-query

   Returns the query in the target of a request.

   :signature: request-query *request* => *query*
   :parameter request: An instance of :class:`<request>`.
   :value query: A :drm:`<byte-string>`, such as ``"q=dylan"``, or :drm:`#f` if the target has no
     question mark. Any ``%`` escapes have not been decoded.

.. function:: request-header

   Returns the value of a header field of a request.

   :signature: request-header *request* *name* => *value*
   :parameter request: An instance of :class:`<request>`.
   :parameter name: A :drm:`<byte-string>`. Case is ignored.
   :value value: A :drm:`<byte-string>`, or :drm:`#f` if there is no such field. If there is more
     than one, their values are joined with ``", "``.

.. function:: request-host

   Returns the name of the host that a request is for.

   :signature: request-host *request* => *host*
   :parameter request: An instance of :class:`<request>`.
   :value host: A :drm:`<byte-string>` in lowercase, without a port, such as
     ``"example.com"`` or ``"[::1]"``. It is :drm:`#f` if the request doesn't say.

.. function:: request-secure?

   Returns whether the client used TLS to send a request.

   :signature: request-secure? *request* => *secure?*
   :parameter request: An instance of :class:`<request>`.
   :value secure?: A :drm:`<boolean>`. If there is a proxy in front of the server, this
     is about the connection from the proxy.

.. function:: request-client-address

   Returns the IP address from which a request was sent. If there is a proxy it is that
   of the proxy.

   :signature: request-client-address *request* => *address*
   :parameter request: An instance of :class:`<request>`.
   :value address: A :drm:`<byte-string>`, such as ``"127.0.0.1"``.

.. function:: request-query-parameters

   Returns the names and values in the query of a request.

   :signature: request-query-parameters *request* => *parameters*
   :parameter request: An instance of :class:`<request>`.
   :value parameters: An instance of :class:`<parameters>`, which is empty if there is no
     query.

   Signals :class:`<http-status-error>` if there is an invalid ``%`` escape.

   .. code-block:: dylan

      // For /search?q=open+dylan this is "open dylan".
      parameter-value(request.request-query-parameters, "q")

.. function:: request-cookies

   Returns the names and values of the cookies in a request. The values are exactly as
   received.

   :signature: request-cookies *request* => *cookies*
   :parameter request: An instance of :class:`<request>`.
   :value cookies: An instance of :class:`<parameters>`.

.. method:: read-body-bytes
   :specializer: <request>

   Returns the next piece of the body of a request, waiting for it if necessary.

   :signature: read-body-bytes *request* => *data* *bpos* *epos*
   :parameter request: An instance of :class:`<request>`.
   :value data: An instance of ``<byte-vector>``. It must not be modified.
   :value bpos: The index in ``data`` of the start of the piece.
   :value epos: The index in ``data`` of the end of the piece. It is the same as ``bpos`` only at
     the end of the body, or if there is no body.

   Nothing is copied, so the piece is valid only until the next call. This handler returns the size
   of the body:

   .. code-block:: dylan

      define function count-bytes (request :: <request>, response :: <response>) => ()
        iterate loop (total = 0)
          let (data, bpos, epos) = read-body-bytes(request);
          if (bpos < epos)
            loop(total + epos - bpos)
          else
            format(response, "%d\n", total);
          end;
        end;
      end function;

   Signals an error if the body is invalid, exceeds a limit, or doesn't arrive in time. If the
   handler doesn't handle that, the client gets a response with the right status code. A handler
   that doesn't need the body can ignore it.

.. class:: <incomplete-body-error>
   :sealed:

   Signalled by ``read-body-bytes`` if the client closed the connection before
   the end of the body, or if there was an error the last time it was called.

   :superclasses: ``<http-error>``

.. class:: <http-status-error>
   :sealed:

   Ends a request with an error response.

   :superclasses: ``<http-error>``

.. function:: http-status-error-status

   Returns the status code of an :class:`<http-status-error>`.

   :signature: http-status-error-status *error* => *status*
   :parameter error: An instance of :class:`<http-status-error>`.
   :value status: An :drm:`<integer>`.

.. function:: http-status-error

   Signals an :class:`<http-status-error>`. If a handler doesn't handle it, the client
   gets a response with the status code and message, instead of anything the handler has
   already written. Nothing is logged as an error.

   :signature: http-status-error *status* *format-string* #rest *format-arguments* => ()
   :parameter status: An :drm:`<integer>` from 400 to 599.
   :parameter format-string: A :drm:`<string>`. The message is sent to the client.
   :parameter #rest format-arguments: Instances of :drm:`<object>`.

   .. code-block:: dylan

      let user = find-user(id)
                   | http-status-error($status-not-found, "there is no user %s", id);

Forms
-----

.. function:: request-form

   Reads a form from the body of a request.

   :signature: request-form *request* #key *maximum-bytes* => *parameters* *files*
   :parameter request: An instance of :class:`<request>`. None of the body can have been
     read.
   :parameter #key maximum-bytes: A limit on the total size of the names and values,
     including files, because they are all kept in memory. The default is 1 MB.
   :value parameters: An instance of :class:`<parameters>`, with the fields that aren't
     files.
   :value files: A :drm:`<sequence>` of :class:`<form-file>`.

   The type of the body can be ``application/x-www-form-urlencoded`` or
   ``multipart/form-data``. If the body isn't a valid form this signals an error for
   which the client gets the right response: ``$status-unsupported-media-type`` for any
   other type, ``$status-content-too-large`` if it exceeds the limit, or
   ``$status-bad-request``.

.. class:: <form-file>
   :sealed:

   A file in a form.

   :superclasses: :drm:`<object>`

.. function:: form-file-name

   Returns the name of the form field that a file is in.

   :signature: form-file-name *file* => *name*
   :parameter file: An instance of :class:`<form-file>`.
   :value name: A :drm:`<byte-string>`.

.. function:: form-file-filename

   Returns the name that a file has on the client.

   :signature: form-file-filename *file* => *filename*
   :parameter file: An instance of :class:`<form-file>`.
   :value filename: A :drm:`<byte-string>`, which may be empty. Don't use this as the
     name of a file on the server, because the client can send anything, such as
     ``"../../etc/passwd"``.

.. function:: form-file-content-type

   Returns the content type of a file, according to the client.

   :signature: form-file-content-type *file* => *content-type*
   :parameter file: An instance of :class:`<form-file>`.
   :value content-type: A :drm:`<byte-string>`.

.. function:: form-file-contents

   Returns the contents of a file.

   :signature: form-file-contents *file* => *contents*
   :parameter file: An instance of :class:`<form-file>`.
   :value contents: An instance of ``<byte-vector>``.

.. function:: do-form-parts

   Calls a function for each part of a ``multipart/form-data`` body, as it arrives. Use
   this instead of :func:`request-form` for files that are too large to keep in memory.

   :signature: do-form-parts *function* *request* => ()
   :parameter function: A :drm:`<function>` that is called with a :class:`<form-part>`,
     which is valid only until it returns.
   :parameter request: An instance of :class:`<request>`. None of the body can have been
     read.

   Use ``read-body-bytes`` to read the contents of a part. There is no limit on its size,
   except for the ``body-bytes`` limit of the server. Errors are signalled as for
   :func:`request-form`.

   .. code-block:: dylan

      do-form-parts(method (part)
                      if (part.form-part-name = "video")
                        iterate loop ()
                          let (data, bpos, epos) = read-body-bytes(part);
                          if (bpos < epos)
                            write(file-stream, data, start: bpos, end: epos);
                            loop();
                          end;
                        end;
                      end;
                    end,
                    request);

This library also exports :class:`<form-part>` and its accessors, and
:class:`<parameters>` and its functions, from the :doc:`http-shared`.

Responses
---------

.. class:: <response>
   :sealed:

   The response to a request, which is also an output stream for its body.

   :superclasses: ``<stream>``

   Use ``write``, ``format`` and other stream functions to write the body. The elements may be
   bytes, or characters with codes less than 256.

   Nothing is sent until the handler returns, unless more than 16 KB is written or
   ``force-output`` is called. After that the status and header fields can't be changed, and the
   body is sent in pieces, using the chunked transfer coding.

   Like a :class:`<request>`, an instance is valid only until the handler returns.

.. function:: response-status

   Returns the status code of a response. It is ``$status-ok`` unless it has been set.

   :signature: response-status *response* => *status*
   :parameter response: An instance of :class:`<response>`.
   :value status: An :drm:`<integer>`.

.. function:: response-status-setter

   Sets the status code of a response.

   :signature: response-status-setter *status* *response* => *status*
   :parameter status: An :drm:`<integer>` from 200 to 599.
   :parameter response: An instance of :class:`<response>`.
   :value status: The same status code.

   If the status code is one for which there can't be a body, such as ``$status-no-content``,
   anything written to the response is discarded.

.. function:: response-header

   Returns the value of a header field that has been set.

   :signature: response-header *response* *name* => *value*
   :parameter response: An instance of :class:`<response>`.
   :parameter name: A :drm:`<byte-string>`. Case is ignored.
   :value value: A :drm:`<byte-string>`, or :drm:`#f` if the field has not been set.

.. function:: response-header-setter

   Sets the value of a header field, replacing any earlier one.

   :signature: response-header-setter *value* *response* *name* => *value*
   :parameter value: A :drm:`<byte-string>`.
   :parameter response: An instance of :class:`<response>`.
   :parameter name: A :drm:`<byte-string>`.
   :value value: The same value.

   Signals :class:`<http-server-error>` if the name isn't valid, or the value has a control
   character other than tab. The server sets ``Connection``, ``Content-Length`` and
   ``Transfer-Encoding`` itself, so setting them is an error too. It also sets ``Date`` if the
   handler doesn't.

.. function:: add-response-header

   Adds a header field, without replacing any others that have the same name.

   :signature: add-response-header *response* *name* *value* => ()
   :parameter response: An instance of :class:`<response>`.
   :parameter name: A :drm:`<byte-string>`.
   :parameter value: A :drm:`<byte-string>`.

   Signals :class:`<http-server-error>` in the same cases as
   :func:`response-header-setter`.

.. function:: add-response-cookie

   Adds a ``Set-Cookie`` field.

   :signature: add-response-cookie *response* *name* *value* #key *path* *domain* *max-age* *expires* *secure?* *http-only?* *same-site* => ()
   :parameter response: An instance of :class:`<response>`.
   :parameter name: A :drm:`<byte-string>`.
   :parameter value: A :drm:`<byte-string>`.

   See :func:`format-cookie` in the :doc:`http-shared` for the other arguments. By
   default scripts can't read the cookie, and it isn't sent with requests made by other
   sites except when the user follows a link.

.. function:: send-redirect

   Sends a response that tells the client to use a different URL.

   :signature: send-redirect *response* *url* #key *status* => ()
   :parameter response: An instance of :class:`<response>`. Nothing can have been written
     to it.
   :parameter url: A :drm:`<byte-string>`, which may be a whole URL or only a path. If
     any of it comes from the request, check it first, so that nobody can make links to
     your server that lead somewhere else.
   :parameter #key status: The status code. The default is ``$status-found``. After
     handling a ``POST`` request, use ``$status-see-other``.

.. function:: send-response

   Sends a response for which the whole body is available. This is faster than writing the body to
   the response, especially if it is large.

   :signature: send-response *response* *body* #key *start* *end* => ()
   :parameter response: An instance of :class:`<response>`. Nothing can have been written to it.
   :parameter body: A :drm:`<byte-string>` or ``<byte-vector>``.
   :parameter #key start: The index in ``body`` at which to start. The default is 0.
   :parameter #key end: The index in ``body`` at which to stop. The default is its size.

   Set the status and header fields first. Nothing can be written to the response afterwards.

Files
-----

.. class:: <static-files>
   :sealed:

   Serves the files in a directory and its subdirectories. The path of the route must end
   with ``{path*}``.

   :superclasses: :class:`<resource>`

   :keyword required directory: The directory, as a :drm:`<string>` or a ``<locator>``.
     It must exist.
   :keyword index-files: A :drm:`<sequence>` of names of files to look for if the path is
     that of a directory. The first one that exists is served. The default is
     ``#("index.html")``.
   :keyword listings?: Whether to respond with a list of the files if the path is that of
     a directory with no index file. The default is :drm:`#f`, in which case the response
     has status code 404.
   :keyword hidden-files?: Whether to serve files and directories whose names start with
     a dot. The default is :drm:`#f`.
   :keyword cache-control: The value of the ``Cache-Control`` field for every file, or
     :drm:`#f`, the default, for none.

   .. code-block:: dylan

      add-route(server, "/static/{path*}",
                make(<static-files>, directory: "/var/www", cache-control: "max-age=3600"));

   A symbolic link is followed only if it leads to somewhere in the same directory. If
   the path of a directory doesn't end with a slash, the client is redirected to the path
   that does. See also :func:`send-file`, which sends the files.

.. function:: send-file

   Responds to a request with the contents of a file.

   :signature: send-file *request* *response* *file* #key *content-type* => ()
   :parameter request: An instance of :class:`<request>`.
   :parameter response: An instance of :class:`<response>`. Nothing can have been written
     to it, but header fields may have been set.
   :parameter file: A :drm:`<string>` or a ``<locator>``.
   :parameter #key content-type: A :drm:`<byte-string>`. The default depends on the
     extension of the file name.

   Sets ``ETag``, ``Last-Modified`` and ``Accept-Ranges``, unless the handler has. If the
   method is ``GET`` or ``HEAD``, the response is ``$status-not-modified`` if the client
   already has the current version, or ``$status-precondition-failed`` if the request
   asks for some other version. For ``GET`` only, the request may ask for one range of
   bytes. If it asks for more than one, the whole file is sent.

   Signals ``<file-system-error>`` if the file can't be read. This doesn't check the name
   in any way, so don't use a name that comes from the request.

Logging
-------

.. class:: <access-log>
   :sealed:

   A log with one line for each request.

   :superclasses: :drm:`<object>`

   :keyword file: The file to add to, as a :drm:`<string>` or a ``<locator>``. It is
     created if it doesn't exist.
   :keyword stream: A :drm:`<stream>` to write to instead. The server doesn't close it.
   :keyword format: ``#"combined"``, the default, or ``#"common"``, which leaves out the
     last two fields.

   .. code-block:: dylan

      make(<http-server>,
           listeners: #("127.0.0.1:8080"),
           access-log: make(<access-log>, file: "/var/log/headlong/access.log"));

   The fields are the client address, two that are always ``-``, the time, the first line
   of the request, the status code, the number of bytes of the body that were sent, and
   the ``Referer`` and ``User-Agent`` fields of the request. Characters that could be
   confusing are written as ``\xHH``.

   ::

      127.0.0.1 - - [10/Oct/2026:13:55:36 -0700] "GET /a HTTP/1.1" 200 2326 "-" "curl/8.14.1"

   A separate thread writes to the file several times a second. Because of that, lines
   may be slightly out of order. If it can't keep up, lines are discarded, and the number
   of them is logged as an error. :func:`stop-server` writes everything that remains. An
   access log can be used by only one server.
