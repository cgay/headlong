The http-server library
=======================

An HTTP server library. So far it supports only routes that match a path exactly.

.. current-library:: http-server
.. current-module:: http-server

.. code-block:: dylan

   define function hello (request :: <request>, response :: <response>) => ()
     response-header(response, "Content-Type") := "text/plain";
     format(response, "Hello, %s!\n", request-header(request, "User-Agent"));
   end function;

   let server = make(<http-server>, listeners: #("127.0.0.1:8080"));
   add-route(server, "/hello", hello);
   start-server(server);
   wait-for-server(server);

The constants for status codes, such as ``$status-not-found``, are in the :doc:`http-shared`.

Servers
-------

.. class:: <http-server>
   :sealed:

   :superclasses: :drm:`<object>`

   :keyword required listeners: A :drm:`<sequence>` of strings, each with the host and port of an
     address on which to accept connections, such as ``"127.0.0.1:8080"``, ``"0.0.0.0:80"`` or
     ``"[::1]:8080"``. If the port is 0 the operating system chooses one, which
     :func:`http-server-ports` returns.
   :keyword limits: An instance of ``<http-limits>``, from the :doc:`http-shared`. A request that
     exceeds a limit gets an error response.
   :keyword maximum-connections: The number of connections that may be open at once. Others wait
     until one is closed. Each open connection uses a thread, even when it is idle. The default
     is 1000.
   :keyword idle-timeout: How long to keep a connection open when there is no request. The default
     is 60 seconds.
   :keyword head-timeout: How long the client may take to send the whole head of a request, once
     it has started. If it takes longer it gets a 408 response. The default is 30 seconds.
   :keyword body-timeout: How long to wait each time the handler needs more of the request body.
     The default is 30 seconds.
   :keyword response-timeout: How long to wait for the client to receive each part of a response,
     of up to 256 KB. The default is 30 seconds.

   Timeouts are in seconds, and may be any positive :drm:`<real>`, or :drm:`#f` to wait forever.

   Signals :class:`<http-server-error>` if any of the arguments is invalid.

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

.. function:: add-route

   Adds a function to handle requests for a path.

   :signature: add-route *server* *path* *function* #key *methods* => ()
   :parameter server: An instance of :class:`<http-server>` that has not been started.
   :parameter path: A :drm:`<byte-string>` that starts with a slash. It must be the same as the
     path in the request, including any ``%`` escapes.
   :parameter function: The handler, a :drm:`<function>` that takes a :class:`<request>` and a
     :class:`<response>`. Its values are ignored.
   :parameter #key methods: A :drm:`<sequence>` of the request methods to handle, as strings. The
     default is ``#("GET")``.

   Signals :class:`<http-server-error>` if there is already a route for the same path and method.

   A ``HEAD`` request is handled by the function for ``GET`` if there isn't one for ``HEAD``. The
   server leaves out the body of the response. If there is no route for the path, the response has
   status code 404, and if there is one but not for the method, 405.

   Handlers are called in many threads at the same time. If a handler signals an :drm:`<error>`
   that it doesn't handle, a message is written to standard error and the client gets a 500
   response. If part of the response had already been sent the connection is closed instead.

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

.. function:: send-response

   Sends a response for which the whole body is available. This is faster than writing the body to
   the response, especially if it is large.

   :signature: send-response *response* *body* #key *start* *end* => ()
   :parameter response: An instance of :class:`<response>`. Nothing can have been written to it.
   :parameter body: A :drm:`<byte-string>` or ``<byte-vector>``.
   :parameter #key start: The index in ``body`` at which to start. The default is 0.
   :parameter #key end: The index in ``body`` at which to stop. The default is its size.

   Set the status and header fields first. Nothing can be written to the response afterwards.
