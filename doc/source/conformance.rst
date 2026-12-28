Conformance
===========

Requirements of the HTTP specifications, and the tests that cover them.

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
   * - RFC 3986, 2.1
     - A ``%`` must be followed by two hexadecimal digits.
     - ``test-percent-decode``
   * - RFC 6265, 4.1.1
     - Cookies must be sent with only the characters that are allowed.
     - ``test-format-cookie``
   * - RFC 7578, 4.2
     - Each part of a form must have a ``Content-Disposition`` of ``form-data`` with a
       name.
     - ``test-invalid-multipart``
   * - RFC 7578, 4.4
     - The type of a part is ``text/plain`` if it doesn't have a ``Content-Type``.
     - ``test-multipart-form``
   * - RFC 2046, 5.1.1
     - A delimiter may be followed by blanks. Anything before the first or after the last
       must be ignored.
     - ``test-multipart-form``
   * - RFC 9110, 5.6.7
     - Dates must be accepted in all three formats, and sent in the preferred one. A
       two-digit year that seems to be more than 50 years in the future must be taken to
       be in the past.
     - ``test-http-date``, ``test-full-year``
   * - RFC 9110, 8.8.3.2
     - Weak and strong comparison of entity tags.
     - ``test-etag-matches``
   * - RFC 9110, 12.5.1
     - The most specific media range that matches a type takes precedence. A weight of 0
       means not acceptable.
     - ``test-best-media-type``
   * - RFC 9110, 14.1.2
     - Byte ranges, including one that is longer than the content, and one with very
       large numbers.
     - ``test-parse-byte-range``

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
     - ``test-simple-response``
   * - RFC 9110, 8.6
     - A 204 response must not have a ``Content-Length``. Nor does a 304 response, for which it
       would have to be that of the response to a ``GET`` request.
     - ``test-status-without-body``
   * - RFC 9110, 9.3.2
     - The response to ``HEAD`` must not have a body, and should have the same fields as for
       ``GET``.
     - ``test-head-request``
   * - RFC 9110, 9.3.7
     - The response to ``OPTIONS`` should list the methods that are allowed.
       ``OPTIONS *`` applies to the server in general.
     - ``test-options``
   * - RFC 9110, 10.1.1
     - ``Expect: 100-continue`` is answered when the handler starts to read the body, and must be
       ignored in an HTTP/1.0 request.
     - ``test-expect-continue``
   * - RFC 9110, 13.1.1
     - ``If-Match`` must use the strong comparison, and the method must not be performed
       if it's false.
     - ``test-conditional-requests``
   * - RFC 9110, 13.1.2
     - ``If-None-Match`` must use the weak comparison. If it's false for ``GET`` or
       ``HEAD`` the response must be a 304.
     - ``test-conditional-requests``
   * - RFC 9110, 13.1.3 and 13.1.4
     - ``If-Modified-Since`` and ``If-Unmodified-Since`` must be ignored if the date is
       invalid, or if there is respectively an ``If-None-Match`` or ``If-Match`` field.
     - ``test-conditional-requests``
   * - RFC 9110, 13.1.5
     - ``Range`` must be ignored if the condition in ``If-Range`` is false. That uses the
       strong comparison, or an exact match of a date.
     - ``test-range-requests``
   * - RFC 9110, 13.2.2
     - The order in which conditions are evaluated.
     - ``test-conditional-requests``
   * - RFC 9110, 14.2
     - ``Range`` must be ignored if the method isn't ``GET``.
     - ``test-range-requests``, ``test-send-file``
   * - RFC 9110, 14.4
     - A 206 response, and a 416 response, should have a ``Content-Range``.
     - ``test-range-requests``
   * - RFC 9110, 15.4.5
     - A 304 response must have the ``ETag`` that a 200 response would have.
     - ``test-conditional-requests``
   * - RFC 9110, 15.3.6
     - A 205 response must not have a body.
     - ``test-status-without-body``
   * - RFC 9110, 15.5.6
     - A 405 response must have an ``Allow`` field.
     - ``test-routes``
   * - RFC 9112, 3.2.2
     - A server must accept a target that is a complete URI, and must then ignore
       ``Host``.
     - ``test-request-accessors``, ``test-virtual-hosts``
   * - RFC 10008, 2
     - A ``QUERY`` request without a ``Content-Type`` must fail. It gets a 400. It's up
       to the handler to check that the type is right.
     - ``test-query-method``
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

The client
----------

The tests are in ``http-client-test-suite``.

.. list-table::
   :header-rows: 1
   :widths: 14 56 30

   * - Section
     - Requirement
     - Test
   * - RFC 9110, 7.2
     - A client must send ``Host``, and should send it first.
     - ``test-request-head``
   * - RFC 9110, 8.6
     - A client should send ``Content-Length`` with an empty body if the method usually
       has one, and not otherwise.
     - ``test-request-head``, ``test-request-methods``
   * - RFC 9110, 9.2.2
     - A request must not be repeated automatically unless its method is idempotent.
     - ``test-retry``
   * - RFC 9110, 15.2
     - A client must accept interim (1xx) responses, and may ignore them.
     - ``test-response-in-pieces``
   * - RFC 9110, 15.4
     - Redirects: how each status changes the method, the limit on their number, and that
       credentials aren't sent to another server.
     - ``test-redirects``, ``test-redirect-limit``, ``test-redirect-credentials``
   * - RFC 9110, 15.4
     - A relative ``Location`` is resolved as described in RFC 3986, section 5.
     - ``test-resolve-url``, ``test-redirects``
   * - RFC 9112, 6.3
     - How the end of a response is found, including those that never have a body.
     - ``test-responses-without-body``, ``test-body-until-close``
   * - RFC 9112, 8
     - A response that ends early is incomplete.
     - ``test-incomplete-response``
   * - RFC 9112, 9.3
     - A connection must not be used again if the response says so, or is HTTP/1.0
       without ``Connection: keep-alive``.
     - ``test-connection-reuse``
   * - RFC 9112, 9.5
     - A client should watch for an error response while it sends a body, and stop
       sending if it gets one.
     - ``test-early-error-response``
   * - RFC 9110, 4.3.4
     - A client must check that a server's certificate is for the host in the URL, and
       report it or close the connection if not. It signals an error.
     - ``test-https-certificates``
   * - RFC 9112, 9.8
     - A client must treat a response as incomplete if TLS ends without a closing alert
       and the response has no length.
     - ``test-truncated-response``

HTTP/2
------

For the server, every change is also checked with
`h2spec <https://github.com/summerwind/h2spec>`_, which ``tools/run-h2spec.py`` runs.
These are in ``http2-test-suite``, except for those whose names start with
``test-http2``, which are in ``http-server-test-suite`` or, for clients,
``http-client-test-suite``.

.. list-table::
   :header-rows: 1
   :widths: 14 56 30

   * - Section
     - Requirement
     - Test
   * - RFC 9113, 3.4
     - A connection must start with the preface and a SETTINGS frame.
     - ``test-session-start``, ``test-invalid-session-start``
   * - RFC 9113, 4 to 6
     - What isn't allowed in each type of frame, and whether that is an error for a
       stream or for the connection. Unknown types, flags and settings are ignored.
     - ``test-connection-errors``, ``test-stream-errors``, ``test-ignored-frames``
   * - RFC 9113, 4.3
     - A header block may be divided into any frames, with nothing between them.
     - ``test-header-blocks``
   * - RFC 9113, 5.1.2
     - Streams above the limit must be refused.
     - ``test-maximum-streams``
   * - RFC 9113, 5.2 and 6.9
     - Flow control, in both directions, including a change that makes a window negative.
     - ``test-receive-windows``, ``test-growing-windows``, ``test-send-windows``,
       ``test-http2-large-upload``
   * - RFC 9113, 6.8
     - A server that is closing a connection should send GOAWAY, and finish what it
       accepted.
     - ``test-close-session``, ``test-http2-stop-server``
   * - RFC 9113, 8.1.1
     - A malformed request must be a stream error. That includes a body that doesn't
       match ``Content-Length``.
     - ``test-http2-invalid-requests``, ``test-body-length``
   * - RFC 9113, 8.2 and 8.3
     - Field names must be lowercase, fields about the connection aren't allowed, several
       ``Cookie`` fields must be joined, and the rules for pseudo-header fields.
     - ``test-http2-invalid-requests``, ``test-http2-request``
   * - RFC 9113, 10.5
     - Limits on what a client can make the server do, such as with many resets, empty
       frames or requests for replies.
     - ``test-maximum-streams``, ``test-header-limits``, ``test-too-many-replies``
   * - RFC 9113, 3.4 and 6.5.2
     - A client must send the preface first, and can forbid server push. It does.
     - ``test-client-session-start``, ``test-client-connection-errors``
   * - RFC 9113, 5.1.2
     - A client must not have more streams than the server allows.
     - ``test-client-maximum-streams``, ``test-http2-maximum-streams``
   * - RFC 9113, 8.1
     - A client must accept a complete response even if the server doesn't want the rest
       of the request.
     - ``test-client-early-response``, ``test-http2-early-error``
   * - RFC 9113, 8.1.1
     - A client must not accept a malformed response.
     - ``test-client-stream-errors``, ``test-http2-responses``
   * - RFC 9113, 8.7
     - A request may be sent again if the server says that it wasn't processed.
     - ``test-client-refused-streams``, ``test-http2-refused-streams``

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
* If a request asks for more than one range, the whole content is sent. RFC 9110, section
  14.2, allows this.
* Conditions are evaluated only for files, and only for ``GET`` and ``HEAD``. The server
  can't know the entity tag of anything that a handler generates.
* The segments ``.`` and ``..`` aren't removed from the path of a request, which RFC
  3986, section 6.2.2.3, suggests. They are compared with routes like any others, and
  never match a file.
* An unknown method gets a 405 response if there is a route for the path. RFC 9110,
  section 9.1, recommends 501.
