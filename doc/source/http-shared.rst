The http-shared library
=======================

Code shared by the client and server libraries: the HTTP/1.1 parser, and functions for
parsing the values of header fields, cookies and forms. Most programs need only the
status codes.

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

.. function:: copy-header-fields

   Returns a copy of some header fields that stays valid when the data they were parsed
   from is overwritten.

   :signature: copy-header-fields *fields* => *copy*
   :parameter fields: An instance of :class:`<header-fields>`.
   :value copy: A new instance of :class:`<header-fields>`.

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

.. function:: valid-header-name?

   Returns whether a string can be the name of a header field.

   :signature: valid-header-name? *name* => *valid?*
   :parameter name: A :drm:`<byte-string>`.
   :value valid?: A :drm:`<boolean>`.

.. function:: valid-header-value?

   Returns whether a string can be the value of a header field, which means that it has
   no control character except tab. The value of a field must be checked before it is
   sent, because a line end in it could be used to add other fields, or a whole message.

   :signature: valid-header-value? *value* => *valid?*
   :parameter value: A :drm:`<byte-string>`.
   :value valid?: A :drm:`<boolean>`.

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

.. function:: http-limits-head-bytes

   Returns the limit on the size of the start line and header fields together.

   :signature: http-limits-head-bytes *limits* => *nbytes*
   :parameter limits: An instance of :class:`<http-limits>`.
   :value nbytes: An :drm:`<integer>`.

.. function:: http-limits-body-bytes

   Returns the limit on the length of a body.

   :signature: http-limits-body-bytes *limits* => *nbytes*
   :parameter limits: An instance of :class:`<http-limits>`.
   :value nbytes: An :drm:`<integer>`, or :drm:`#f` if there is no limit.

Header field values
-------------------

.. function:: http-date

   Formats a time for a field such as ``Last-Modified``.

   :signature: http-date *time* => *date*
   :parameter time: An instance of ``<time>``, from the ``time`` library.
   :value date: A :drm:`<byte-string>`, such as ``"Sun, 06 Nov 1994 08:49:37 GMT"``.

.. function:: parse-http-date

   Parses a date in the format returned by :func:`http-date`, or in either of the
   obsolete formats in RFC 9110, section 5.6.7.

   :signature: parse-http-date *date* => *time*
   :parameter date: A :drm:`<byte-string>`.
   :value time: An instance of ``<time>``, or :drm:`#f` if the date is invalid.

.. function:: parse-parameterized-value

   Parses a value that is followed by parameters, such as that of ``Content-Type``.

   :signature: parse-parameterized-value *string* => *value* *parameters*
   :parameter string: A :drm:`<byte-string>`, such as ``"Text/HTML; charset=utf-8"``.
   :value value: The value in lowercase, such as ``"text/html"``.
   :value parameters: An instance of :class:`<parameters>`. The names are in lowercase,
     and quotes have been removed from the values.

.. function:: best-media-type

   Chooses the media type that a client wants most (RFC 9110, section 12.5.1).

   :signature: best-media-type *accept* *available* => *media-type*
   :parameter accept: The value of the ``Accept`` field, or :drm:`#f` if there isn't one.
   :parameter available: A :drm:`<sequence>` of media types, as strings, with the
     preferred one first.
   :value media-type: A member of ``available``, or :drm:`#f` if none is acceptable.

.. function:: media-type-quality

   Returns how much a client wants a media type.

   :signature: media-type-quality *accept* *media-type* => *quality*
   :parameter accept: The value of the ``Accept`` field.
   :parameter media-type: A :drm:`<byte-string>`.
   :value quality: An :drm:`<integer>` from 0, for a type that isn't acceptable, to 1000.

.. function:: etag-matches?

   Whether an entity tag is in the value of an ``If-Match``, ``If-None-Match`` or
   ``If-Range`` field.

   :signature: etag-matches? *field-value* *etag* #key *weak?* => *matches?*
   :parameter field-value: A :drm:`<byte-string>`: a list of entity tags, or ``"*"``,
     which matches any.
   :parameter etag: The current entity tag, including its quotes.
   :parameter #key weak?: Whether to use the weak comparison, as ``If-None-Match``
     requires. The default is :drm:`#f`.
   :value matches?: A :drm:`<boolean>`.

.. function:: parse-byte-range

   Parses the value of a ``Range`` field.

   :signature: parse-byte-range *field-value* *total* => *kind* *bpos* *epos*
   :parameter field-value: A :drm:`<byte-string>`, such as ``"bytes=0-499"``.
   :parameter total: The size of the whole content.
   :value kind: ``#"part"``, ``#"unsatisfiable"`` if the content doesn't have any of the
     range, or ``#"whole"`` if the field must be ignored. The last includes a request for
     more than one range.
   :value bpos: The index of the first byte.
   :value epos: The index after the last byte.

.. function:: token-character?

   Whether a character may be in a token, such as a method or the name of a field.

   :signature: token-character? *char* => *token?*
   :parameter char: A ``<byte-character>``.
   :value token?: A :drm:`<boolean>`.

Parameters
----------

.. class:: <parameters>
   :sealed:

   Named strings, such as those in a query, a form or cookies.

   :superclasses: :drm:`<object>`

   They are in the order received. There may be more than one with the same name. Names
   are case-sensitive. The functions :drm:`size` and :drm:`empty?` can be used.

.. function:: parameter-value

   Returns the first value with a given name.

   :signature: parameter-value *parameters* *name* => *value*
   :parameter parameters: An instance of :class:`<parameters>`.
   :parameter name: A :drm:`<byte-string>`.
   :value value: A :drm:`<byte-string>`, or :drm:`#f` if there isn't one.

.. function:: parameter-values

   Returns all the values with a given name.

   :signature: parameter-values *parameters* *name* => *values*
   :parameter parameters: An instance of :class:`<parameters>`.
   :parameter name: A :drm:`<byte-string>`.
   :value values: A :drm:`<sequence>` of strings.

.. function:: do-parameters

   Calls a function with each name and value.

   :signature: do-parameters *function* *parameters* => ()
   :parameter function: A :drm:`<function>` of two arguments.
   :parameter parameters: An instance of :class:`<parameters>`.

.. function:: add-parameter

   Adds a value, without replacing any others that have the same name.

   :signature: add-parameter *parameters* *name* *value* => ()
   :parameter parameters: An instance of :class:`<parameters>`.
   :parameter name: A :drm:`<byte-string>`.
   :parameter value: A :drm:`<byte-string>`.

Percent-encoding
----------------

.. function:: percent-encode

   Escapes a string for use in a URL.

   :signature: percent-encode *string* #key *safe* => *encoded*
   :parameter string: A :drm:`<byte-string>`.
   :parameter #key safe: A :drm:`<byte-string>` of characters not to escape, in addition
     to letters, digits and ``-._~``. The default is empty, which is right for one
     segment of a path or one name or value in a query.
   :value encoded: A :drm:`<byte-string>`.

.. function:: percent-decode

   Replaces each ``%`` escape with the byte that it stands for.

   :signature: percent-decode *string* #key *start* *end* *plus?* => *decoded*
   :parameter string: A :drm:`<byte-string>`.
   :parameter #key start: The index at which to start. The default is 0.
   :parameter #key end: The index at which to stop. The default is the size of the
     string.
   :parameter #key plus?: Whether to replace ``+`` with a space, as in a form. The
     default is :drm:`#f`.
   :value decoded: A :drm:`<byte-string>`.

   Signals :class:`<http-value-error>` if there is an invalid escape.

Cookies
-------

.. function:: parse-cookies

   Parses the value of a ``Cookie`` field.

   :signature: parse-cookies *field-value* #key *parameters* => *parameters*
   :parameter field-value: A :drm:`<byte-string>`.
   :parameter #key parameters: An instance of :class:`<parameters>` to add to. The
     default is a new one.
   :value parameters: An instance of :class:`<parameters>`.

.. function:: format-cookie

   Makes the value of a ``Set-Cookie`` field.

   :signature: format-cookie *name* *value* #key *path* *domain* *max-age* *expires*
     *secure?* *http-only?* *same-site* => *field-value*
   :parameter name: A :drm:`<byte-string>`.
   :parameter value: A :drm:`<byte-string>`. It can't have spaces, control characters,
     characters that aren't ASCII, or any of ``",;\``. Use :func:`percent-encode` if it
     might.
   :parameter #key path: The start of the paths for which the client is to send the
     cookie. The default is the directory of the path of the request.
   :parameter #key domain: The client is to send the cookie to this host and all its
     subdomains. The default is only the host that the request was for.
   :parameter #key max-age: How many seconds the client is to keep the cookie. If this
     and ``expires`` are :drm:`#f`, the default, that is until the browser is closed. 0
     deletes it.
   :parameter #key expires: The ``<time>`` until which the client is to keep the cookie.
   :parameter #key secure?: Whether to send it only over HTTPS. The default is :drm:`#f`.
   :parameter #key http-only?: Whether to hide it from scripts. The default is :drm:`#t`.
   :parameter #key same-site: When to send it with requests that are made by other sites:
     ``#"strict"`` for never, ``#"lax"`` for only when the user follows a link,
     ``#"none"`` for always, or :drm:`#f` to let the client decide. The default is
     ``#"lax"``.
   :value field-value: A :drm:`<byte-string>`.

   Signals :class:`<http-error>` if any of the arguments is invalid.

Forms
-----

.. function:: format-urlencoded-form

   Returns a query, or a body of type ``application/x-www-form-urlencoded``.

   :signature: format-urlencoded-form *parameters* => *string*
   :parameter parameters: An instance of :class:`<parameters>`.
   :value string: A :drm:`<byte-string>`, such as ``"a=1&b=x%20y"``.

.. function:: parse-urlencoded-form

   Parses a query, or a body of type ``application/x-www-form-urlencoded``.

   :signature: parse-urlencoded-form *string* #key *parameters* => *parameters*
   :parameter string: A :drm:`<byte-string>`.
   :parameter #key parameters: An instance of :class:`<parameters>` to add to. The
     default is a new one.
   :value parameters: An instance of :class:`<parameters>`.

   Signals :class:`<http-value-error>` if there is an invalid ``%`` escape.

.. class:: <multipart-reader>
   :sealed:

   Reads the parts of a ``multipart/form-data`` body. Use :func:`make-multipart-reader`
   to make one.

   :superclasses: :drm:`<object>`

.. function:: make-multipart-reader

   Returns a reader for the body of a message.

   :signature: make-multipart-reader *message* *content-type* => *reader*
   :parameter message: Any object for which there is a method on :func:`read-body-bytes`.
   :parameter content-type: The value of the ``Content-Type`` field of the message.
   :value reader: An instance of :class:`<multipart-reader>`.

   Signals :class:`<http-value-error>` if the content type doesn't have a valid boundary.

.. function:: next-form-part

   Returns the next part of a form, after skipping anything that hasn't been read of the
   one before.

   :signature: next-form-part *reader* => *part*
   :parameter reader: An instance of :class:`<multipart-reader>`.
   :value part: An instance of :class:`<form-part>`, or :drm:`#f` if there are no more.

   Signals :class:`<http-value-error>` if the body is invalid.

.. class:: <form-part>
   :sealed:

   One field of a form. Its contents can be read with :func:`read-body-bytes`, until the
   next part is asked for.

   :superclasses: :drm:`<object>`

.. function:: form-part-name

   Returns the name of a form field.

   :signature: form-part-name *part* => *name*
   :parameter part: An instance of :class:`<form-part>`.
   :value name: A :drm:`<byte-string>`.

.. function:: form-part-filename

   Returns the name that a file has on the client.

   :signature: form-part-filename *part* => *filename*
   :parameter part: An instance of :class:`<form-part>`.
   :value filename: A :drm:`<byte-string>`, or :drm:`#f` if the part isn't a file. Don't
     use this as the name of a file on the server, because the client can send anything.

.. function:: form-part-content-type

   Returns the content type of a part.

   :signature: form-part-content-type *part* => *content-type*
   :parameter part: An instance of :class:`<form-part>`.
   :value content-type: A :drm:`<byte-string>`. It is ``"text/plain"`` if the part
     doesn't say.

Assembling messages
-------------------

.. class:: <byte-buffer>
   :sealed:

   A vector of bytes that grows as needed. Reusing one for many messages avoids
   allocating memory for each.

   :superclasses: :drm:`<object>`

.. function:: byte-buffer-bytes

   Returns the vector that has the contents of a buffer. It is replaced when the buffer
   grows.

   :signature: byte-buffer-bytes *buffer* => *bytes*
   :parameter buffer: An instance of :class:`<byte-buffer>`.
   :value bytes: A ``<byte-vector>``. Only the first :func:`byte-buffer-count` elements
     are meaningful.

.. function:: byte-buffer-count

   Returns the number of bytes in a buffer.

   :signature: byte-buffer-count *buffer* => *count*
   :parameter buffer: An instance of :class:`<byte-buffer>`.
   :value count: An :drm:`<integer>`.

.. function:: byte-buffer-count-setter

   Discards what is at the end of a buffer, or all of it, by setting the number of bytes.

   :signature: byte-buffer-count-setter *count* *buffer* => *count*
   :parameter count: An :drm:`<integer>` that isn't larger than the present number.
   :parameter buffer: An instance of :class:`<byte-buffer>`.
   :value count: The same as the argument.

.. function:: byte-buffer-string

   Returns the contents of a buffer.

   :signature: byte-buffer-string *buffer* => *string*
   :parameter buffer: An instance of :class:`<byte-buffer>`.
   :value string: A new :drm:`<byte-string>`.

.. function:: put-byte

   Adds one byte to a buffer.

   :signature: put-byte *buffer* *byte* => ()
   :parameter buffer: An instance of :class:`<byte-buffer>`.
   :parameter byte: An :drm:`<integer>` from 0 to 255.

.. function:: put-bytes

   Adds part of a sequence of bytes to a buffer.

   :signature: put-bytes *buffer* *bytes* *bpos* *epos* => ()
   :parameter buffer: An instance of :class:`<byte-buffer>`.
   :parameter bytes: A ``<byte-vector>``, a :drm:`<byte-string>` or a ``<buffer>``.
   :parameter bpos: The index of the first byte to add.
   :parameter epos: The index after the last byte to add.

.. function:: put-string

   Adds a string to a buffer.

   :signature: put-string *buffer* *string* => ()
   :parameter buffer: An instance of :class:`<byte-buffer>`.
   :parameter string: A :drm:`<byte-string>`.

.. function:: put-integer

   Adds the digits of an integer to a buffer.

   :signature: put-integer *buffer* *n* *radix* => ()
   :parameter buffer: An instance of :class:`<byte-buffer>`.
   :parameter n: An :drm:`<integer>` that isn't negative.
   :parameter radix: 10 or 16, for example. Letters are in lowercase.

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

.. class:: <http-value-error>
   :sealed:

   Signalled when something in a message is invalid, but the message as a whole was
   received correctly. The connection can still be used.

   :superclasses: :class:`<http-error>`

Threads
-------

.. function:: wait-with-timeout

   Like ``wait-for`` with a timeout, but may also return early, so call it in a loop that
   looks at what the thread is waiting for. In Open Dylan 2026.2 ``wait-for`` itself
   occasionally signals an error when it has a timeout.

   :signature: wait-with-timeout *notification* *timeout* => ()
   :parameter notification: A ``<notification>``. The thread must hold its lock.
   :parameter timeout: How long to wait, in seconds.
