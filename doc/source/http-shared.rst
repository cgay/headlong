The http-shared library
=======================

Code shared by the client and server libraries: the HTTP/1.1 parser. Most programs don't need
to use this library directly.

.. current-library:: http-shared
.. current-module:: http-shared

The parser does no I/O. It is given the data received so far, as a ``<byte-vector>`` and a range
of indices, and says whether there is enough. This parses a request from a socket:

.. code-block:: dylan

   let head = make(<request-head>);
   let buffer = sock.socket-input-buffer;
   iterate loop ()
     let next = parse-head(head, buffer.buffer-data, buffer.buffer-bpos, buffer.buffer-epos);
     if (next)
       buffer.buffer-bpos := next;      // The body, if any, starts here.
     elseif (receive-bytes(sock) > 0)
       loop();
     else
       error("connection closed");
     end;
   end;
   head.request-head-method;                           // "GET"
   header-value(head.message-head-fields, "Host");     // "example.com"

The parser is strict: where the specifications let a recipient choose between repairing an
invalid message and rejecting it, it nearly always rejects it. See :doc:`conformance`.

Message heads
-------------

.. class:: <message-head>
   :sealed:
   :abstract:

   The start line and header fields of a message.

   :superclasses: :drm:`<object>`

   :keyword limits: An instance of :class:`<http-limits>`. The default has the default value for
     every limit.

   An instance can be used for any number of messages, one after another, to avoid allocating a
   new one for each. It doesn't copy the data that it is parsed from. Once that data is
   overwritten or moved, for example by receiving more data into the same socket buffer, any
   strings that are still needed must already have been retrieved.

.. class:: <request-head>
   :sealed:

   The head of a request.

   :superclasses: :class:`<message-head>`

.. class:: <response-head>
   :sealed:

   The head of a response.

   :superclasses: :class:`<message-head>`

.. generic-function:: parse-head
   :sealed:

   Parses a message head, if all of it is there.

   :signature: parse-head *head* *data* *bpos* *epos* => *next*
   :parameter head: An instance of :class:`<message-head>`, in which to store the result.
   :parameter data: An instance of ``<byte-vector>``.
   :parameter bpos: The index in ``data`` of the start of the message.
   :parameter epos: The index in ``data`` of the end of the data received so far.
   :value next: The index of the first byte after the head, or :drm:`#f` if the head is not
     complete.

   If the result is :drm:`#f`, call this again with the same ``head`` after receiving more data.
   ``bpos`` must be the start of the same message, but the data may have been moved.

   Signals :class:`<http-parse-error>` if the head is invalid or exceeds a limit. For a request
   this includes a missing or invalid ``Host`` field, and fields that don't make it clear where
   the body ends. After an error, the other values in ``head`` are meaningless.

   In a response, a field value that continues on another line, which is obsolete, is made into
   one line by overwriting the line end in ``data`` with spaces.

.. function:: message-head-fields

   Returns the header fields of a message.

   :signature: message-head-fields *head* => *fields*
   :parameter head: An instance of :class:`<message-head>`.
   :value fields: An instance of :class:`<header-fields>`. It is always the same one for a given
     ``head``.

.. function:: message-head-minor-version

   Returns the minor version of HTTP: 0 for HTTP/1.0, or 1 for HTTP/1.1 or any later 1.x. Any
   other major version is an error.

   :signature: message-head-minor-version *head* => *version*
   :parameter head: An instance of :class:`<message-head>`.
   :value version: 0 or 1.

.. function:: request-head-method

   Returns the method of a request. Methods are case-sensitive.

   :signature: request-head-method *head* => *method*
   :parameter head: An instance of :class:`<request-head>`.
   :value method: An instance of :drm:`<byte-string>`, such as ``"GET"``. It must not be modified.

.. function:: request-head-target

   Returns the target of a request, exactly as received.

   :signature: request-head-target *head* => *target*
   :parameter head: An instance of :class:`<request-head>`.
   :value target: A new :drm:`<byte-string>`.

.. function:: request-head-target-form

   Returns which of the four forms a request's target has.

   :signature: request-head-target-form *head* => *form*
   :parameter head: An instance of :class:`<request-head>`.
   :value form: ``#"origin"`` for a path and optional query, ``#"absolute"`` for a complete URI,
     ``#"authority"`` for the host and port of a ``CONNECT`` request, or ``#"asterisk"`` for
     ``OPTIONS *``.

   Only the scheme of a complete URI has been checked.

.. function:: response-head-status

   Returns the status code of a response.

   :signature: response-head-status *head* => *status*
   :parameter head: An instance of :class:`<response-head>`.
   :value status: An integer from 100 to 999.

.. function:: response-head-reason

   Returns the text that follows the status code.

   :signature: response-head-reason *head* => *reason*
   :parameter head: An instance of :class:`<response-head>`.
   :value reason: A new :drm:`<byte-string>`. It is often empty.

Header fields
-------------

.. class:: <header-fields>
   :sealed:

   The fields of a header or trailer section, in the order received.

   :superclasses: :drm:`<object>`

   :drm:`size` returns the number of fields, and :drm:`empty?` whether there are none. Each line
   is a separate field, even if another has the same name. Strings are made only when one of the
   functions below is called.

.. function:: header-value

   Returns the value of the field with a given name.

   :signature: header-value *fields* *name* => *value*
   :parameter fields: An instance of :class:`<header-fields>`.
   :parameter name: A :drm:`<byte-string>`. Case is ignored.
   :value value: A :drm:`<byte-string>`, or :drm:`#f` if there is no such field. If there is more
     than one, their values are joined with ``", "``, which has the same meaning for any field
     that is allowed to be repeated, except ``Set-Cookie``. Use :func:`header-values` for that.

.. function:: header-values

   Returns the values of all fields with a given name.

   :signature: header-values *fields* *name* => *values*
   :parameter fields: An instance of :class:`<header-fields>`.
   :parameter name: A :drm:`<byte-string>`. Case is ignored.
   :value values: A :drm:`<sequence>` of strings, one for each field. Lists within a value are not
     separated.

.. function:: header-has-token?

   Returns whether a field whose value is a comma-separated list, such as ``Connection``, has a
   given element.

   :signature: header-has-token? *fields* *name* *token* => *found?*
   :parameter fields: An instance of :class:`<header-fields>`.
   :parameter name: A :drm:`<byte-string>`. Case is ignored. If there is more than one field with
     this name they are treated as one list.
   :parameter token: A :drm:`<byte-string>`. Case is ignored.
   :value found?: A :drm:`<boolean>`.

.. function:: find-header-field

   Returns the index of the first field with a given name.

   :signature: find-header-field *fields* *name* #key *start* => *index*
   :parameter fields: An instance of :class:`<header-fields>`.
   :parameter name: A :drm:`<byte-string>`. Case is ignored.
   :parameter #key start: The index at which to start looking. The default is 0.
   :value index: An integer, or :drm:`#f` if there is no such field.

.. function:: header-field-name

   Returns the name of the field at a given index, as received.

   :signature: header-field-name *fields* *index* => *name*
   :parameter fields: An instance of :class:`<header-fields>`.
   :parameter index: An integer from 0 up to but not including the number of fields.
   :value name: A new :drm:`<byte-string>`.

.. function:: header-field-value

   Returns the value of the field at a given index, without the whitespace around it.

   :signature: header-field-value *fields* *index* => *value*
   :parameter fields: An instance of :class:`<header-fields>`.
   :parameter index: An integer from 0 up to but not including the number of fields.
   :value value: A new :drm:`<byte-string>`.

Message bodies
--------------

.. function:: request-body-framing

   Returns how the end of a request's body is determined.

   :signature: request-body-framing *head* => *framing* *content-length*
   :parameter head: An instance of :class:`<request-head>`.
   :value framing: ``#"none"`` if there is no body, ``#"length"`` if its length is known, or
     ``#"chunked"`` if it must be decoded with a :class:`<chunked-decoder>`.
   :value content-length: The length in bytes if ``framing`` is ``#"length"``, otherwise :drm:`#f`.

.. function:: response-body-framing

   Returns how the end of a response's body is determined.

   :signature: response-body-framing *head* *request-method* => *framing* *content-length*
   :parameter head: An instance of :class:`<response-head>`.
   :parameter request-method: The method of the request that this is a response to. For example,
     the response to a ``HEAD`` request never has a body.
   :value framing: One of the values that :func:`request-body-framing` returns, or
     ``#"until-close"`` if the body ends when the connection is closed.
   :value content-length: The length in bytes if ``framing`` is ``#"length"``, otherwise :drm:`#f`.

   Signals :class:`<http-parse-error>` if the fields don't make it clear where the body ends.

.. class:: <chunked-decoder>
   :sealed:

   The state of decoding one body that has the ``chunked`` transfer coding.

   :superclasses: :drm:`<object>`

   :keyword limits: An instance of :class:`<http-limits>`. The default has the default value for
     every limit.

.. function:: decode-chunked

   Finds the next piece of data in a chunked body.

   :signature: decode-chunked *decoder* *data* *bpos* *epos* => *body-bpos* *body-epos* *next*
   :parameter decoder: An instance of :class:`<chunked-decoder>`.
   :parameter data: An instance of ``<byte-vector>``.
   :parameter bpos: The index in ``data`` at which to start.
   :parameter epos: The index in ``data`` of the end of the data received so far.
   :value body-bpos: The index in ``data`` of the start of a piece of the body.
   :value body-epos: The index in ``data`` of the end of that piece.
   :value next: The index in ``data`` of the first byte that has not been consumed.

   If the piece is not empty, use it and then call this again starting at ``next``. If it is
   empty, either the body is finished, which :func:`chunked-decoder-finished?` tells, or more
   data must be received. In that case the next call must start with any bytes from ``next`` to
   ``epos``, followed by the new data.

   Signals :class:`<http-parse-error>` if the encoding is invalid or exceeds a limit.

.. generic-function:: read-body-bytes
   :open:

   Returns the next piece of the body of a message that is being received, waiting for it if
   necessary.

   :signature: read-body-bytes *message* => *data* *bpos* *epos*
   :parameter message: The message. The server library has a method for :class:`<request>`.
   :value data: An instance of ``<byte-vector>``. It must not be modified.
   :value bpos: The index in ``data`` of the start of the piece.
   :value epos: The index in ``data`` of the end of the piece. It is the same as ``bpos`` only at
     the end of the body.

   Nothing is copied, so the piece is valid only until the next call with the same message.

.. function:: chunked-decoder-finished?

   Returns whether the whole body has been decoded, including the trailer section.

   :signature: chunked-decoder-finished? *decoder* => *finished?*
   :parameter decoder: An instance of :class:`<chunked-decoder>`.
   :value finished?: An instance of :drm:`<boolean>`.

.. function:: chunked-decoder-trailers

   Returns the trailer fields, which are sent after a chunked body.

   :signature: chunked-decoder-trailers *decoder* => *trailers*
   :parameter decoder: An instance of :class:`<chunked-decoder>`.
   :value trailers: An instance of :class:`<header-fields>`. It is empty until the body is
     finished.

   Don't treat these as if they were header fields. A sender could use them to add a field that
   was not seen by something that checked the header.

Limits
------

.. class:: <http-limits>
   :sealed:

   Limits on the size of the messages that will be accepted. Exceeding one signals
   :class:`<http-parse-error>`. Instances can't be changed, and may be shared by threads.

   :superclasses: :drm:`<object>`

   :keyword head-bytes: The size of the start line and header fields together, and separately, of
     the trailer section. The default is 65536, which is also the most that a socket's input
     buffer can hold by default.
   :keyword target-bytes: The length of a request target. The default is 8192.
   :keyword field-bytes: The length of one header or trailer field, including its name. The
     default is 16384.
   :keyword field-count: The number of header fields, and separately, of trailer fields. The
     default is 100.
   :keyword chunk-extension-bytes: The total length of the chunk extensions in one body. They are
     ignored. The default is 16384.
   :keyword body-bytes: The length of a body, after decoding any chunks. The default is :drm:`#f`,
     which means there is no limit.

Status codes
------------

These constants are integers. The library uses them wherever it needs a status code, but any
integer from 100 to 999 can be received in a response.

.. list-table::
   :header-rows: 1

   * - Constant
     - Value
     - Meaning
   * - ``$status-continue``
     - 100
     - Continue
   * - ``$status-switching-protocols``
     - 101
     - Switching Protocols
   * - ``$status-processing``
     - 102
     - Processing
   * - ``$status-early-hints``
     - 103
     - Early Hints
   * - ``$status-ok``
     - 200
     - OK
   * - ``$status-created``
     - 201
     - Created
   * - ``$status-accepted``
     - 202
     - Accepted
   * - ``$status-non-authoritative-information``
     - 203
     - Non-Authoritative Information
   * - ``$status-no-content``
     - 204
     - No Content
   * - ``$status-reset-content``
     - 205
     - Reset Content
   * - ``$status-partial-content``
     - 206
     - Partial Content
   * - ``$status-multi-status``
     - 207
     - Multi-Status
   * - ``$status-already-reported``
     - 208
     - Already Reported
   * - ``$status-im-used``
     - 226
     - IM Used
   * - ``$status-multiple-choices``
     - 300
     - Multiple Choices
   * - ``$status-moved-permanently``
     - 301
     - Moved Permanently
   * - ``$status-found``
     - 302
     - Found
   * - ``$status-see-other``
     - 303
     - See Other
   * - ``$status-not-modified``
     - 304
     - Not Modified
   * - ``$status-use-proxy``
     - 305
     - Use Proxy
   * - ``$status-temporary-redirect``
     - 307
     - Temporary Redirect
   * - ``$status-permanent-redirect``
     - 308
     - Permanent Redirect
   * - ``$status-bad-request``
     - 400
     - Bad Request
   * - ``$status-unauthorized``
     - 401
     - Unauthorized
   * - ``$status-payment-required``
     - 402
     - Payment Required
   * - ``$status-forbidden``
     - 403
     - Forbidden
   * - ``$status-not-found``
     - 404
     - Not Found
   * - ``$status-method-not-allowed``
     - 405
     - Method Not Allowed
   * - ``$status-not-acceptable``
     - 406
     - Not Acceptable
   * - ``$status-proxy-authentication-required``
     - 407
     - Proxy Authentication Required
   * - ``$status-request-timeout``
     - 408
     - Request Timeout
   * - ``$status-conflict``
     - 409
     - Conflict
   * - ``$status-gone``
     - 410
     - Gone
   * - ``$status-length-required``
     - 411
     - Length Required
   * - ``$status-precondition-failed``
     - 412
     - Precondition Failed
   * - ``$status-content-too-large``
     - 413
     - Content Too Large
   * - ``$status-uri-too-long``
     - 414
     - URI Too Long
   * - ``$status-unsupported-media-type``
     - 415
     - Unsupported Media Type
   * - ``$status-range-not-satisfiable``
     - 416
     - Range Not Satisfiable
   * - ``$status-expectation-failed``
     - 417
     - Expectation Failed
   * - ``$status-misdirected-request``
     - 421
     - Misdirected Request
   * - ``$status-unprocessable-content``
     - 422
     - Unprocessable Content
   * - ``$status-locked``
     - 423
     - Locked
   * - ``$status-failed-dependency``
     - 424
     - Failed Dependency
   * - ``$status-too-early``
     - 425
     - Too Early
   * - ``$status-upgrade-required``
     - 426
     - Upgrade Required
   * - ``$status-precondition-required``
     - 428
     - Precondition Required
   * - ``$status-too-many-requests``
     - 429
     - Too Many Requests
   * - ``$status-request-header-fields-too-large``
     - 431
     - Request Header Fields Too Large
   * - ``$status-unavailable-for-legal-reasons``
     - 451
     - Unavailable For Legal Reasons
   * - ``$status-internal-server-error``
     - 500
     - Internal Server Error
   * - ``$status-not-implemented``
     - 501
     - Not Implemented
   * - ``$status-bad-gateway``
     - 502
     - Bad Gateway
   * - ``$status-service-unavailable``
     - 503
     - Service Unavailable
   * - ``$status-gateway-timeout``
     - 504
     - Gateway Timeout
   * - ``$status-http-version-not-supported``
     - 505
     - HTTP Version Not Supported
   * - ``$status-variant-also-negotiates``
     - 506
     - Variant Also Negotiates
   * - ``$status-insufficient-storage``
     - 507
     - Insufficient Storage
   * - ``$status-loop-detected``
     - 508
     - Loop Detected
   * - ``$status-network-authentication-required``
     - 511
     - Network Authentication Required

.. function:: status-reason

   Returns the reason phrase for a status code.

   :signature: status-reason *status* => *reason*
   :parameter status: An :drm:`<integer>`.
   :value reason: A :drm:`<byte-string>`, such as ``"Not Found"``, or :drm:`#f` if the status code
     isn't in the table above.

Errors
------

.. class:: <http-error>
   :open:

   The superclass of errors signalled by the HTTP libraries.

   :superclasses: :drm:`<simple-error>`

.. class:: <http-parse-error>
   :sealed:

   Signalled when a received message is invalid or exceeds a limit. The connection can't be used
   for any more messages, because there is no way to tell where the next one starts.

   :superclasses: :class:`<http-error>`

   :keyword status: The status code. The default is ``$status-bad-request``.

.. function:: http-parse-error-status

   Returns the status code with which a server should respond to an invalid request. It has no
   meaning for an invalid response.

   :signature: http-parse-error-status *error* => *status*
   :parameter error: An instance of :class:`<http-parse-error>`.
   :value status: ``$status-bad-request``, ``$status-content-too-large``,
     ``$status-uri-too-long``, ``$status-request-header-fields-too-large``,
     ``$status-not-implemented``, or ``$status-http-version-not-supported``.
