The http-client library
=======================

An HTTP client library.

.. current-library:: http-client
.. current-module:: http-client

To get a whole response at once:

.. code-block:: dylan

   let response = http-get("http://example.com/");
   if (response.client-response-status == $status-ok)
     format-out("%s", response.client-response-text);
   end;

To read a response as a stream, without keeping all of it in memory:

.. code-block:: dylan

   with-http-response (response = "http://example.com/big")
     iterate loop ()
       let line = read-line(response, on-end-of-stream: #f);
       if (line)
         process-line(line);
         loop();
       end;
     end;
   end;

To look at the data without copying it:

.. code-block:: dylan

   with-http-response (response = "http://example.com/big")
     iterate loop ()
       let (data, bpos, epos) = read-body-bytes(response);
       if (bpos < epos)
         consume(data, bpos, epos);
         loop();
       end;
     end;
   end;

For an ``https`` URL the server's certificate is checked, and a request signals
``<tls-certificate-error>``, from the ``tls-sockets`` library, if it isn't valid or is
for some other host. By default the authorities that the system trusts are used. To trust
others, make a client with a context of its own:

.. code-block:: dylan

   let context = make(<tls-client-context>, certificate-authorities: "authorities.pem");
   let client = make(<http-client>, tls-context: context);
   http-get("https://example.com/", client: client);

HTTP/2 is used for an ``https`` URL if the server supports it, and otherwise HTTP/1.1.
Requests that are made at the same time then share one connection. For a client with a
context of its own that must be allowed by the context, with
``protocols: #("h2", "http/1.1")``. See :doc:`using-http2` for when HTTP/1.1 is better.

The constants for status codes, such as ``$status-ok``, are in
the :doc:`http-shared`. This library also exports ``<parameters>``, ``add-parameter`` and
``read-body-bytes`` from there.

Requests
--------

.. function:: http-request

   Makes a request and reads the whole response.

   :signature: http-request *method* *url* #key *client* *headers* *body* *content-type*
     *follow-redirects* *check-status* *connect-timeout* *read-timeout* *total-timeout*
     => *response*
   :parameter method: The request method, which is case-sensitive, such as ``"GET"``. It
     may be any except ``"CONNECT"``.
   :parameter url: A :drm:`<string>`, a complete URL. Characters that aren't allowed in a
     URL must be percent-encoded. A fragment is ignored. A user name or password is an
     error.
   :parameter #key client: An instance of :class:`<http-client>`. By default one that is
     shared by all callers is used.
   :parameter #key headers: Header fields to send, as a :drm:`<sequence>` in which names
     and values alternate, such as ``#("Accept", "text/html", "Accept-Language", "en")``.
     ``Connection``, ``Content-Length`` and ``Transfer-Encoding`` are not allowed, since
     the library sets them. ``Host`` and ``User-Agent`` replace the usual ones.
   :parameter #key body: The body of the request, or :drm:`#f`, the default, for none.

     * A :drm:`<byte-string>` or ``<byte-vector>`` is sent as it is.
     * An instance of ``<parameters>``, or a :drm:`<string-table>` whose values are
       strings, is sent like an HTML form, as ``application/x-www-form-urlencoded``.
     * A ``<stream>`` of bytes or characters is sent up to its end, in chunks, so its
       size doesn't have to be known. It isn't closed.

   :parameter #key content-type: The value of the ``Content-Type`` field, a
     :drm:`<byte-string>`. The default is :drm:`#f`, which leaves it out unless the body
     is a form.
   :parameter #key follow-redirects: Whether to follow redirects. The default is
     :drm:`#t`.
   :parameter #key check-status: If true, a response with a status of 400 or more signals
     :class:`<http-response-error>`. The default is :drm:`#f`.
   :parameter #key connect-timeout: See :class:`<http-client>`.
   :parameter #key read-timeout: See :class:`<http-client>`.
   :parameter #key total-timeout: See :class:`<http-client>`.
   :value response: An instance of :class:`<client-response>`.

   A redirect with status 303 is followed with a ``GET`` request, or ``HEAD`` if that was
   the method. So is one with status 301 or 302 if the method was ``POST``. Otherwise the
   method and body stay the same. The ``Authorization``, ``Cookie``, ``Host`` and
   ``Proxy-Authorization`` fields are left out if the redirect is to a different scheme,
   host or port. If a redirect can't be followed, because its ``Location`` is missing or
   invalid or because the body was a stream, it is returned as the response.

   If the server closes a connection that was used before, without sending any of the
   response, the request is sent again on a new connection, but only if the method is one
   that can safely be repeated: ``GET``, ``HEAD``, ``PUT``, ``DELETE``, ``OPTIONS``,
   ``TRACE`` or ``QUERY``. With HTTP/2 the server can say that it ignored a request, and
   then any request is sent again, up to three times, unless the body is a stream.

   Signals:

   * :class:`<http-client-error>` if an argument is invalid.
   * :class:`<too-many-redirects-error>`, or :class:`<http-response-error>` if
     *check-status* is true.
   * ``<http-parse-error>``, from the :doc:`http-shared`, if the response is invalid or
     exceeds one of the limits of the client.
   * :class:`<incomplete-response-error>` if the server closes the connection too early.
   * A ``<socket-error>``, from the ``sockets`` library, for any problem with the
     network. In particular, it is a ``<socket-timeout-error>`` if one of the timeouts
     expires.

.. function:: http-get

   Makes a ``GET`` request and reads the whole response.

   :signature: http-get *url* #key #all-keys => *response*
   :parameter url: See :func:`http-request`.
   :parameter #key #all-keys: The same as for :func:`http-request`.
   :value response: An instance of :class:`<client-response>`.

.. function:: http-head

   Makes a ``HEAD`` request, for which the response has no body.

   :signature: http-head *url* #key #all-keys => *response*
   :parameter url: See :func:`http-request`.
   :parameter #key #all-keys: The same as for :func:`http-request`.
   :value response: An instance of :class:`<client-response>`.

.. function:: http-delete

   Makes a ``DELETE`` request and reads the whole response.

   :signature: http-delete *url* #key #all-keys => *response*
   :parameter url: See :func:`http-request`.
   :parameter #key #all-keys: The same as for :func:`http-request`.
   :value response: An instance of :class:`<client-response>`.

.. function:: http-post

   Makes a ``POST`` request and reads the whole response.

   :signature: http-post *url* *body* #key #all-keys => *response*
   :parameter url: See :func:`http-request`.
   :parameter body: See :func:`http-request`.
   :parameter #key #all-keys: The same as for :func:`http-request`.
   :value response: An instance of :class:`<client-response>`.

.. function:: http-put

   Makes a ``PUT`` request and reads the whole response.

   :signature: http-put *url* *body* #key #all-keys => *response*
   :parameter url: See :func:`http-request`.
   :parameter body: See :func:`http-request`.
   :parameter #key #all-keys: The same as for :func:`http-request`.
   :value response: An instance of :class:`<client-response>`.

.. function:: http-patch

   Makes a ``PATCH`` request and reads the whole response.

   :signature: http-patch *url* *body* #key #all-keys => *response*
   :parameter url: See :func:`http-request`.
   :parameter body: See :func:`http-request`.
   :parameter #key #all-keys: The same as for :func:`http-request`.
   :value response: An instance of :class:`<client-response>`.

.. function:: http-query

   Makes a ``QUERY`` request (RFC 10008) and reads the whole response. This is like
   ``GET``, but with a body that says what is wanted. The *content-type* should be given.

   :signature: http-query *url* *body* #key #all-keys => *response*
   :parameter url: See :func:`http-request`.
   :parameter body: See :func:`http-request`.
   :parameter #key #all-keys: The same as for :func:`http-request`.
   :value response: An instance of :class:`<client-response>`.

.. function:: open-http-response

   Makes a request, and returns as soon as the head of the response has been received.

   :signature: open-http-response *url* #key *method* #all-keys => *response*
   :parameter url: See :func:`http-request`.
   :parameter #key method: The request method. The default is ``"GET"``.
   :parameter #key #all-keys: The same as for :func:`http-request`.
   :value response: An instance of :class:`<client-response>`, which the caller must
     close.

   Normally :macro:`with-http-response` is easier to use.

.. macro:: with-http-response
   :statement:

   Makes a request, and executes a body with a variable bound to the response, which can
   be read as a stream. The response is closed afterwards.

   :macrocall:
     .. parsed-literal::
        with-http-response (`variable` = `url`, #rest `options`)
          `body`
        end

   :parameter variable: A Dylan variable name.
   :parameter url: A Dylan expression. See :func:`http-request`.
   :parameter options: Keyword arguments for :func:`open-http-response`.
   :parameter body: A Dylan body.

   :description:

     The values of the body are returned. For example:

     .. code-block:: dylan

        with-http-response (response = url, method: "POST", body: query)
          read-line(response)
        end

Responses
---------

.. class:: <client-response>
   :sealed:

   A response, which is also an input stream for its body.

   :superclasses: ``<stream>``

   All the usual functions for reading streams can be used, except those that change the
   position. Elements are characters, each representing one byte. No character encoding
   is decoded. ``read-body-bytes`` may be used too.

   If the response was returned by :func:`http-request` or one of the similar functions
   then the body has already been read, so nothing has to be closed. Otherwise use
   ``close``, or :macro:`with-http-response`, which does that. After reading to the end
   of the body the connection can be used for another request, even before the response
   is closed. If it is closed before the end, the connection is kept only if the rest of
   the body has already arrived. With HTTP/2 it's always kept, and the server is told not
   to send the rest.

   Reading signals an error if the body is invalid, exceeds a limit or is incomplete, or
   for a problem with the network, as described for :func:`http-request`.

   An instance should be used by only one thread at a time.

.. function:: client-response-status

   Returns the status code of a response.

   :signature: client-response-status *response* => *status*
   :parameter response: An instance of :class:`<client-response>`.
   :value status: An :drm:`<integer>`.

.. function:: client-response-reason

   Returns the reason phrase that follows the status code. It should be used only to show
   to a person.

   :signature: client-response-reason *response* => *reason*
   :parameter response: An instance of :class:`<client-response>`.
   :value reason: A :drm:`<byte-string>`, which may be empty. With HTTP/2 it always is.

.. function:: client-response-header

   Returns the value of a header field.

   :signature: client-response-header *response* *name* => *value*
   :parameter response: An instance of :class:`<client-response>`.
   :parameter name: The name of the field. Case is ignored.
   :value value: A :drm:`<byte-string>`, or :drm:`#f` if there is no such field. If there
     is more than one then the values are joined with commas.

.. function:: client-response-headers

   Returns all the header fields.

   :signature: client-response-headers *response* => *headers*
   :parameter response: An instance of :class:`<client-response>`.
   :value headers: An instance of ``<header-fields>``, from the :doc:`http-shared`.

.. function:: client-response-trailers

   Returns the fields that were sent after the body.

   :signature: client-response-trailers *response* => *trailers*
   :parameter response: An instance of :class:`<client-response>`.
   :value trailers: An instance of ``<header-fields>``. It is empty until the whole body
     has been read.

.. function:: client-response-url

   Returns the URL that the response is for. This is not the one that was requested if
   there was a redirect.

   :signature: client-response-url *response* => *url*
   :parameter response: An instance of :class:`<client-response>`.
   :value url: A :drm:`<byte-string>`.

.. function:: client-response-body

   Returns the body of a response as bytes, first reading whatever hasn't been read yet.

   :signature: client-response-body *response* => *body*
   :parameter response: An instance of :class:`<client-response>`.
   :value body: An instance of ``<byte-vector>``. If some of the body had been read as a
     stream then this is only the rest of it.

   This can be called more than once, and the body can still be read as a stream
   afterwards.

.. function:: client-response-text

   Returns the body of a response as a string, first reading whatever hasn't been read
   yet. This is like :func:`client-response-body`, with each byte converted to a
   character.

   :signature: client-response-text *response* => *text*
   :parameter response: An instance of :class:`<client-response>`.
   :value text: A :drm:`<byte-string>`.

Clients
-------

.. class:: <http-client>
   :sealed:

   Options for requests, and a pool of connections that are used again when possible. A
   program needs to make one only if the default options aren't suitable. It can be used
   by any number of threads at once.

   :superclasses: ``<closable-object>``

   :keyword limits: An instance of ``<http-limits>``, from the :doc:`http-shared`. A
     response that exceeds a limit signals ``<http-parse-error>``.
   :keyword user-agent: The value of the ``User-Agent`` field, or :drm:`#f` not to send
     one. The default is the name and version of this library.
   :keyword maximum-redirects: How many redirects to follow for one request. The default
     is 10.
   :keyword maximum-connections: The number of connections that may be open at once for
     each scheme, host and port. Other requests wait, for up to the connect timeout. The
     default is 100. With HTTP/2 another connection is opened only when the server
     doesn't allow more requests on the others.
   :keyword connect-timeout: How long to wait for a connection, including starting TLS.
     The default is 30 seconds.
   :keyword read-timeout: How long to wait each time for more of a response, or to send
     each part of a request. The default is 60 seconds.
   :keyword total-timeout: How long a request may take altogether, including redirects
     and reading the response. The default is :drm:`#f`.
   :keyword idle-timeout: How long to keep a connection that isn't being used. The
     default is 30 seconds.
   :keyword tls-context: An instance of ``<tls-client-context>``, from the
     ``tls-sockets`` library, for ``https`` URLs. The default is :drm:`#f`, to use one
     that is shared by all clients and trusts the same authorities as the system. Its
     ``protocols:`` should be ``#("h2", "http/1.1")``, or ``#("http/1.1")`` not to use
     HTTP/2, which is also the case without ``protocols:``. Closing the client doesn't
     close the context.

   Timeouts are in seconds, and may be any positive :drm:`<real>`. All except the idle
   timeout may also be :drm:`#f`, to wait forever.

   Signals :class:`<http-client-error>` if any of the arguments is invalid.

   Use ``close`` when a client is no longer needed, to close its connections. Responses
   that are still being read aren't affected. Making another request with it is an error.

Errors
------

.. class:: <http-client-error>
   :sealed:

   Signalled when the library is used incorrectly, for example with an invalid URL.

   :superclasses: ``<http-error>``

.. class:: <incomplete-response-error>
   :sealed:

   Signalled if the server closes the connection before the end of a response. With TLS,
   that includes any connection that ends without the message that says so, when the
   response has no length. The rest of the response may have been cut off by someone
   else.

   :superclasses: ``<http-error>``

.. class:: <too-many-redirects-error>
   :sealed:

   Signalled if there are more redirects than the client allows.

   :superclasses: ``<http-error>``

.. class:: <http-response-error>
   :sealed:

   Signalled if the status of a response is 400 or more, but only for a request with a
   true value for *check-status*.

   :superclasses: ``<http-error>``

.. function:: http-response-error-response

   Returns the response that caused an error. Its body has been read.

   :signature: http-response-error-response *error* => *response*
   :parameter error: An instance of :class:`<http-response-error>`.
   :value response: An instance of :class:`<client-response>`.
