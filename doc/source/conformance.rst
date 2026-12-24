Conformance
===========

Requirements of the HTTP specifications, and the tests that cover them. So far this has only
those that apply to parsing HTTP/1.1 messages and to the parts of the server that are
implemented.

Parsing
-------

The tests are in ``http-shared-test-suite``.

.. list-table::
   :header-rows: 1
   :widths: 14 56 30

   * - Section
     - Requirement
     - Test
   * - RFC 9112, 2.2
     - A server should ignore an empty line before a request line. Any number are ignored, within
       the limit on the size of the head.
     - ``test-empty-lines-before-request``
   * - RFC 9112, 2.2
     - A CR without LF must be rejected or replaced with a space. It is rejected.
     - ``test-bad-request-line``, ``test-bad-status-line``, ``test-bad-field-lines``
   * - RFC 9112, 2.2
     - Whitespace between the start line and the first field must be rejected, or the lines that
       start with it ignored. It is rejected.
     - ``test-bad-field-lines``
   * - RFC 9112, 3
     - An invalid request line should get a 400, and a target that is too long must get a 414.
     - ``test-bad-request-line``, ``test-head-limits``
   * - RFC 9112, 3.2
     - A request with a missing, repeated or invalid ``Host`` must get a 400. ``Host`` may be
       missing only in HTTP/1.0.
     - ``test-host``
   * - RFC 9112, 3.2
     - The forms of a request target, and the methods with which each is allowed.
     - ``test-target-forms``
   * - RFC 9112, 5.1
     - Whitespace before the colon of a field in a request must be rejected with a 400. It is an
       error in a response too.
     - ``test-bad-field-lines``
   * - RFC 9112, 5.2
     - A value continued on another line must be rejected in a request, or the line end replaced
       with spaces. It is rejected in a request, and replaced in a response.
     - ``test-continuation-lines``
   * - RFC 9110, 5.4
     - Fields that are larger than the server wants to process must get a 4xx status. It is 431.
     - ``test-head-limits``
   * - RFC 9110, 5.5
     - CR, LF and NUL in a field value must be rejected or replaced with a space. All control
       characters except tab are rejected.
     - ``test-bad-field-lines``
   * - RFC 9110, 5.6.1
     - Empty list elements must be ignored. This is done for ``Transfer-Encoding``.
     - ``test-request-framing``
   * - RFC 9112, 6.1
     - A message with ``Transfer-Encoding`` and ``Content-Length`` may be rejected. It always is.
     - ``test-transfer-encoding-smuggling``, ``test-response-framing``
   * - RFC 9112, 6.1
     - An HTTP/1.0 message with ``Transfer-Encoding`` must be treated as having faulty framing.
     - ``test-transfer-encoding-smuggling``
   * - RFC 9112, 6.1
     - A request with an unknown transfer coding should get a 501.
     - ``test-transfer-encoding-smuggling``
   * - RFC 9112, 6.3
     - How the length of a body is determined, including that a request must be rejected if
       ``chunked`` is not its last transfer coding, and a message if its ``Content-Length`` is
       invalid. The same valid length may be repeated.
     - ``test-request-framing``, ``test-response-framing``, ``test-content-length-smuggling``
   * - RFC 9112, 7.1
     - The ``chunked`` coding must be decoded, and overflow in a chunk size prevented.
     - ``test-decode-chunked``, ``test-bad-chunked``
   * - RFC 9112, 7.1.1
     - Unknown chunk extensions must be ignored, and their total length should be limited.
     - ``test-chunk-extensions``, ``test-chunked-limits``
   * - RFC 9112, 7.1.2
     - Trailer fields must not be merged with the header fields unless their definitions allow
       it. They are always kept separate.
     - ``test-chunked-trailers``

Server
------

The tests are in ``http-server-test-suite``.

.. list-table::
   :header-rows: 1
   :widths: 14 56 30

   * - Section
     - Requirement
     - Test
   * - RFC 9110, 5.5
     - CR, LF and NUL must not be sent in a field value. Setting a response header field to a value
       that has any control character except tab is an error.
     - ``test-invalid-response-head``
   * - RFC 9110, 6.6.1
     - A server with a clock must send ``Date`` in all 2xx, 3xx and 4xx responses.
     - ``test-simple-response``, ``test-http-date``
   * - RFC 9110, 8.6
     - A 204 response must not have a ``Content-Length``. Nor does a 304 response, for which it
       would have to be that of the response to a ``GET`` request.
     - ``test-status-without-body``
   * - RFC 9110, 9.3.2
     - The response to ``HEAD`` must not have a body, and should have the same fields as for
       ``GET``.
     - ``test-head-request``
   * - RFC 9110, 10.1.1
     - ``Expect: 100-continue`` is answered when the handler starts to read the body, and must be
       ignored in an HTTP/1.0 request.
     - ``test-expect-continue``
   * - RFC 9110, 15.3.6
     - A 205 response must not have a body.
     - ``test-status-without-body``
   * - RFC 9110, 15.5.6
     - A 405 response must have an ``Allow`` field.
     - ``test-routes``
   * - RFC 9112, 3.2.2
     - A server must accept a target that is a complete URI.
     - ``test-request-accessors``
   * - RFC 9112, 6.1
     - ``Transfer-Encoding`` must not be sent to an HTTP/1.0 client, or in a 204 response.
     - ``test-response-to-old-client``, ``test-status-without-body``
   * - RFC 9112, 8
     - A request with an incomplete body must not be treated as complete.
     - ``test-incomplete-body``
   * - RFC 9112, 9.3
     - A connection persists unless either side sends ``Connection: close``, or the request is
       HTTP/1.0 and doesn't have ``Connection: keep-alive``.
     - ``test-keep-alive``
   * - RFC 9112, 9.3
     - To keep a connection open, a server must read the whole request body or close the connection
       after its response.
     - ``test-unread-body``
   * - RFC 9112, 9.3.2
     - Responses to pipelined requests must be sent in the order of the requests.
     - ``test-pipelining``
   * - RFC 9112, 9.6
     - After sending ``Connection: close`` a server must close the connection, and should do so in
       stages so that the client can read the last response.
     - ``test-keep-alive``, ``test-invalid-request``, ``test-unread-body``

Deliberate exceptions
---------------------

These are accepted or rejected contrary to what the specifications say or recommend.

* A line that ends with LF alone is rejected. RFC 9112, section 2.2, allows it to be accepted.
* A response whose only or last transfer coding is not ``chunked`` is rejected, as is one that
  has any other coding before ``chunked``. RFC 9112, section 6.3, says that the body of the first
  kind ends when the connection is closed, but there is no support for decoding it.
* A value continued on another line is rejected in a trailer section, even in a response.
* Whitespace after a chunk size is rejected unless an extension follows it.
* A status line may omit the space after the status code if there is no reason, because many
  servers do.
* The characters ``"<>\^`{|}`` are accepted in a request target, because browsers send them.
* In an absolute-form target only the scheme is checked so far.
* Request paths are compared with routes exactly as they were received, without decoding
  ``%`` escapes. This will change when routes can have variables.
* ``OPTIONS *`` gets a 404 response.
