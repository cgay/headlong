HTTP/2 library
==============

.. current-library:: http2
.. current-module:: http2

The ``http2`` library has the parts of HTTP/2 that don't depend on whether it's used by a
client or a server: header compression (HPACK, :rfc:`7541`), and the frames and streams
of a connection (:rfc:`9113`). The :doc:`http-server` and :doc:`http-client` use it.
Applications don't usually need it.

Header compression
------------------

Each side of a connection has an encoder for the header blocks that it sends, and a
decoder for those that it receives. Both remember fields from earlier blocks, so every
block on a connection must be encoded or decoded, in order, even if it isn't needed. An
instance can be used by only one thread at a time.

To encode a header block, call :func:`start-header-block` and then
:func:`put-header-field` for each field.

.. class:: <hpack-error>

   Signalled when a header block is invalid. The connection must then be closed, with the
   error code COMPRESSION_ERROR, because later blocks can't be decoded.

   :superclasses: ``<http-error>``

.. class:: <hpack-decoder>
   :sealed:

   Decodes the header blocks from one connection.

   :superclasses: :drm:`<object>`

.. function:: hpack-decoder-table-size

   Returns the largest size that the encoder may choose for its table of earlier fields,
   in bytes.

   :signature: hpack-decoder-table-size *decoder* => *size*
   :parameter decoder: An instance of :class:`<hpack-decoder>`.
   :value size: An :drm:`<integer>`. The default is 4096.

.. function:: hpack-decoder-table-size-setter

   Sets the largest size that the encoder may choose for its table. Call this when the
   other side acknowledges a new value for SETTINGS_HEADER_TABLE_SIZE.

   :signature: hpack-decoder-table-size-setter *size* *decoder* => *size*
   :parameter size: An :drm:`<integer>`.
   :parameter decoder: An instance of :class:`<hpack-decoder>`.
   :value size: The same :drm:`<integer>`.

.. function:: decode-header-block

   Decodes a whole header block, and calls a function with each field.

   :signature: decode-header-block *decoder* *data* *bpos* *epos* *receive* #key
     *maximum-size* => *complete?*
   :parameter decoder: An instance of :class:`<hpack-decoder>`.
   :parameter data: A ``<byte-vector>``. If the block was sent in several frames, their
     contents must be put together first.
   :parameter bpos: The index of the first byte of the block.
   :parameter epos: The index after the last byte of the block.
   :parameter receive: A :drm:`<function>` that is called with the name and the value,
     which are instances of :drm:`<byte-string>`, and a :drm:`<boolean>`. If that is
     true, the value is sensitive, and anything that forwards the field must say so too.
     The strings must not be modified. They aren't checked, and may contain any bytes.
   :parameter #key maximum-size: The largest total size of the fields, or :drm:`#f`, the
     default, for no limit. Each counts as the size of its name and value plus 32 bytes,
     as for SETTINGS_MAX_HEADER_LIST_SIZE.
   :value complete?: A :drm:`<boolean>`. It is :drm:`#f` if the fields were larger than
     the maximum. The function wasn't called for those after that point, but the
     connection can still be used.

   Signals :class:`<hpack-error>` if the block is invalid.

.. class:: <hpack-encoder>
   :sealed:

   Encodes the header blocks for one connection.

   :superclasses: :drm:`<object>`

.. function:: hpack-encoder-table-size

   Returns the maximum size of the encoder's table of earlier fields, in bytes.

   :signature: hpack-encoder-table-size *encoder* => *size*
   :parameter encoder: An instance of :class:`<hpack-encoder>`.
   :value size: An :drm:`<integer>`. The default is 4096.

.. function:: hpack-encoder-table-size-setter

   Sets the maximum size of the encoder's table. It must be no more than the value of
   SETTINGS_HEADER_TABLE_SIZE from the other side. That may be very large, so choose a
   limit for the memory to use.

   :signature: hpack-encoder-table-size-setter *size* *encoder* => *size*
   :parameter size: An :drm:`<integer>`.
   :parameter encoder: An instance of :class:`<hpack-encoder>`.
   :value size: The same :drm:`<integer>`.

.. function:: start-header-block

   Must be called at the start of each header block. If the size of the table has
   changed, this adds that to the block.

   :signature: start-header-block *encoder* *buffer* => ()
   :parameter encoder: An instance of :class:`<hpack-encoder>`.
   :parameter buffer: A ``<byte-buffer>``, from the :doc:`http-shared`.

.. function:: put-header-field

   Adds a field to a header block.

   :signature: put-header-field *encoder* *buffer* *name* *value* #key *sensitive?* => ()
   :parameter encoder: An instance of :class:`<hpack-encoder>`.
   :parameter buffer: A ``<byte-buffer>``, from the :doc:`http-shared`.
   :parameter name: A :drm:`<byte-string>`, which HTTP/2 requires to be in lowercase.
   :parameter value: A :drm:`<byte-string>`.
   :parameter #key sensitive?: If true, the value is never put in a table, by this
     encoder or by anything that forwards it, because it may be a secret that is easy to
     guess. This is always so for ``authorization`` and ``proxy-authorization``. The
     default is :drm:`#f`.

Sessions
--------

A session is the state of one connection. It has no socket: one thread at a time, the
reader, receives data and gives it to :func:`process-session-input`, and the session
calls a function to send. The reader never has to wait for the network, but other threads
may, in :func:`read-stream` and :func:`write-stream`. Those can be used by any number of
threads at once, one for each stream.

A session is the server's side of a connection if it has a function to receive requests,
and otherwise the client's. A client calls :func:`open-stream` and :func:`write-stream`
to send a request, and then :func:`read-stream-fields` and :func:`read-stream` to receive
the response.

.. class:: <http2-session>
   :sealed:

   :superclasses: :drm:`<object>`

   :keyword required send: A :drm:`<function>` that sends bytes. Its arguments are a
     ``<byte-vector>`` and the indexes of the first byte and after the last. It is called
     by one thread at a time, and may signal an error, after which nothing more is sent.
   :keyword receive-request: For a server, a :drm:`<function>` that the reader calls with
     each new :class:`<http2-stream>`, and a :drm:`<sequence>` of alternating names and
     values, or :drm:`#f` if the header fields were too large. The fields aren't checked.
     It must not wait for anything that needs the reader. The default is :drm:`#f`, for a
     client.
   :keyword maximum-streams: How many streams a client may have open at once. More are
     refused. The default is 100. This is only for a server.
   :keyword maximum-head-bytes: The largest size of the header fields that the other side
     may send for one stream, both before and after decompression. The default is 65536.

.. function:: start-session

   Sends what must come first on a connection. Call this before using the session for
   anything else.

   :signature: start-session *session* => ()
   :parameter session: An instance of :class:`<http2-session>`.

.. function:: process-session-input

   Handles all the complete frames in a range of bytes. Only the reader may call this.

   :signature: process-session-input *session* *data* *bpos* *epos* => *next*
   :parameter session: An instance of :class:`<http2-session>`.
   :parameter data: A ``<byte-vector>``.
   :parameter bpos: The index of the first byte.
   :parameter epos: The index after the last byte.
   :value next: The index of the first byte that wasn't used, because it's in a frame
     that isn't complete. Pass it again, along with more.

   Afterward, call :func:`flush-session`. Signals :class:`<http2-error>` if the
   connection must be closed.

.. function:: session-output-waiting?

   Returns whether there is anything for :func:`flush-session` to send.

   :signature: session-output-waiting? *session* => *waiting?*
   :parameter session: An instance of :class:`<http2-session>`.
   :value waiting?: A :drm:`<boolean>`.

.. function:: flush-session

   Sends replies, such as acknowledgements, unless another thread is sending. In that
   case the other thread sends them.

   :signature: flush-session *session* => ()
   :parameter session: An instance of :class:`<http2-session>`.

.. function:: close-session

   Says that no more streams will be accepted. Those that were accepted can still be
   used. This doesn't send anything: call :func:`flush-session` afterward.

   :signature: close-session *session* *code* => ()
   :parameter session: An instance of :class:`<http2-session>`.
   :parameter code: The reason, which is one of the
     :ref:`error codes <http2-error-codes>`.

.. function:: end-session-input

   Must be called when nothing more can be received. Threads that are waiting for the
   other side get an error.

   :signature: end-session-input *session* => ()
   :parameter session: An instance of :class:`<http2-session>`.

.. function:: fail-session

   Must be called when nothing more can be received or sent. Any thread that uses a
   stream gets an error.

   :signature: fail-session *session* => ()
   :parameter session: An instance of :class:`<http2-session>`.

.. function:: http2-session-active-count

   Returns the number of streams that haven't been released with :func:`release-stream`.

   :signature: http2-session-active-count *session* => *count*
   :parameter session: An instance of :class:`<http2-session>`.
   :value count: An :drm:`<integer>`.

.. function:: http2-session-closing?

   Returns whether either side has said that there will be no more streams.

   :signature: http2-session-closing? *session* => *closing?*
   :parameter session: An instance of :class:`<http2-session>`.
   :value closing?: A :drm:`<boolean>`.

Streams
-------

.. class:: <http2-stream>
   :sealed:

   One request and its response. In a server the session makes these, and in a client
   :func:`open-stream` does.

   :superclasses: :drm:`<object>`

.. function:: open-stream

   Makes a stream for a new request from a client.

   :signature: open-stream *session* => *stream*
   :parameter session: An instance of :class:`<http2-session>`.
   :value stream: An instance of :class:`<http2-stream>`, or :drm:`#f` if the server
     doesn't allow any more streams now. If :func:`http2-session-closing?` is true, it
     never will.

   The other side doesn't know about the stream until :func:`write-stream` sends the
   header fields.

.. function:: http2-stream-id

   Returns the number that identifies a stream in its session. In a client it's 0 until
   the header fields have been sent.

   :signature: http2-stream-id *stream* => *id*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :value id: An :drm:`<integer>`.

.. function:: http2-stream-ended?

   Returns whether the other side has sent everything. Some of it may not have been read
   yet.

   :signature: http2-stream-ended? *stream* => *ended?*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :value ended?: A :drm:`<boolean>`.

.. function:: read-stream-fields

   Waits for the header fields of a response. Interim responses, such as those with
   status 103, are skipped. This is only for clients.

   :signature: read-stream-fields *stream* #key *timeout* => *fields*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :parameter #key timeout: How long to wait, in seconds. The default is :drm:`#f`, which
     means forever.
   :value fields: A :drm:`<sequence>` of alternating names and values, or :drm:`#f` if
     they were too large. They aren't checked.

   Signals the same errors as :func:`read-stream`.

.. function:: http2-stream-fields-received?

   Returns whether :func:`read-stream-fields` would return at once.

   :signature: http2-stream-fields-received? *stream* => *received?*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :value received?: A :drm:`<boolean>`.

.. function:: http2-stream-trailers

   Returns the fields that a server sent after the body.

   :signature: http2-stream-trailers *stream* => *fields*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :value fields: A :drm:`<sequence>` of alternating names and values. It's empty until
     :func:`read-stream` has returned the end of the body, and always in a server.

.. function:: http2-stream-window

   Returns how many bytes of a body :func:`write-stream` could send now without waiting
   for the other side to allow more.

   :signature: http2-stream-window *stream* => *nbytes*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :value nbytes: An :drm:`<integer>`.

.. function:: expect-stream-bytes

   Says how long the body should be, from the ``Content-Length`` field. The stream is
   reset if that turns out to be wrong.

   :signature: expect-stream-bytes *stream* *count* => *ok?*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :parameter count: An :drm:`<integer>`.
   :value ok?: A :drm:`<boolean>`. It is :drm:`#f` if the body has already ended, and had
     a different length.

.. function:: read-stream

   Waits for more of the body, and allows the other side to send as much again.

   :signature: read-stream *stream* #key *timeout* => *data* *bpos* *epos* *last?*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :parameter #key timeout: How long to wait, in seconds. The default is :drm:`#f`, which
     means forever.
   :value data: A ``<byte-vector>``. It is valid only until the next call for the same
     stream.
   :value bpos: The index of the first byte of the new part.
   :value epos: The index after the last byte. If this is the same as *bpos*, the body
     has ended.
   :value last?: Whether this is known to be all of the body. If not, it may still be.

   Signals ``<socket-timeout-error>``, from the ``sockets`` library, if nothing arrives
   in time, and :class:`<http2-stream-error>` if the stream was reset or the connection
   failed.

.. function:: stream-bytes-available?

   Returns whether :func:`read-stream` would return, or signal an error, at once.

   :signature: stream-bytes-available? *stream* => *available?*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :value available?: A :drm:`<boolean>`.

.. function:: write-stream

   Sends header fields, part of a body, or both.

   :signature: write-stream *stream* *put-fields* *data* *bpos* *epos* *end?* #key
     *timeout* => ()
   :parameter stream: An instance of :class:`<http2-stream>`.
   :parameter put-fields: A :drm:`<function>`, or :drm:`#f` if there are no header
     fields. It is called with another function, which it must call with the name and
     value of each field.
   :parameter data: A ``<byte-vector>`` or :drm:`<byte-string>`.
   :parameter bpos: The index of the first byte to send.
   :parameter epos: The index after the last byte to send. This may be the same as
     *bpos*.
   :parameter end?: Whether this is the end of the request or response.
   :parameter #key timeout: How long to wait, in seconds, each time that the other side
     has to allow more data. The default is :drm:`#f`, which means forever.

   Signals the same errors as :func:`read-stream`.

.. function:: reset-stream

   Ends a stream early, unless both sides have finished with it. What hasn't been read of
   the body is discarded.

   :signature: reset-stream *stream* *code* => ()
   :parameter stream: An instance of :class:`<http2-stream>`.
   :parameter code: The reason, which is one of the
     :ref:`error codes <http2-error-codes>`.

.. function:: release-stream

   Must be called once for each stream, when it won't be used again. It ends the stream
   in the same way as :func:`reset-stream`, so call :func:`flush-session` afterward.
   Until it is called, the stream counts toward a limit, even if the other side reset it,
   so that a client can't make unlimited work by resetting streams.

   :signature: release-stream *stream* *code* => *count*
   :parameter stream: An instance of :class:`<http2-stream>`.
   :parameter code: The reason, if the stream hasn't ended, which is one of the
     :ref:`error codes <http2-error-codes>`.
   :value count: The number of streams in the session that still haven't been released.

Header fields
-------------

.. function:: valid-http2-field?

   Returns whether a header field is allowed in a request or response. The name must be
   in lowercase, and not one that is about the connection, such as ``transfer-encoding``.
   Pseudo-header fields, whose names start with a colon, aren't valid.

   :signature: valid-http2-field? *name* *value* => *valid?*
   :parameter name: A :drm:`<byte-string>`.
   :parameter value: A :drm:`<byte-string>`.
   :value valid?: A :drm:`<boolean>`.

.. function:: valid-http2-value?

   Returns whether the value of any field, including a pseudo-header field, is allowed.

   :signature: valid-http2-value? *value* => *valid?*
   :parameter value: A :drm:`<byte-string>`.
   :value valid?: A :drm:`<boolean>`.

Errors
------

.. class:: <http2-error>
   :sealed:

   Signalled when the other side does something that isn't allowed, and the connection
   must be closed. Pass the code to :func:`close-session`.

   :superclasses: ``<http-error>``

.. function:: http2-error-code

   Returns the code that says what is wrong.

   :signature: http2-error-code *error* => *code*
   :parameter error: An instance of :class:`<http2-error>`.
   :value code: One of the :ref:`error codes <http2-error-codes>`.

.. class:: <http2-stream-error>
   :sealed:

   Signalled when a stream can't be used any more, because either side reset it or the
   connection failed.

   :superclasses: ``<http-error>``

.. function:: http2-stream-refused?

   Returns whether the other side has said that it did nothing with the request, so that
   it's safe to send it again.

   :signature: http2-stream-refused? *error* => *refused?*
   :parameter error: An instance of :class:`<http2-stream-error>`.
   :value refused?: A :drm:`<boolean>`.

.. _http2-error-codes:

The error codes are integers, and are described in :rfc:`9113`, section 7.

.. constant:: $http2-no-error

   NO_ERROR

.. constant:: $http2-protocol-error

   PROTOCOL_ERROR

.. constant:: $http2-internal-error

   INTERNAL_ERROR

.. constant:: $http2-flow-control-error

   FLOW_CONTROL_ERROR

.. constant:: $http2-settings-timeout

   SETTINGS_TIMEOUT

.. constant:: $http2-stream-closed

   STREAM_CLOSED

.. constant:: $http2-frame-size-error

   FRAME_SIZE_ERROR

.. constant:: $http2-refused-stream

   REFUSED_STREAM

.. constant:: $http2-cancel

   CANCEL

.. constant:: $http2-compression-error

   COMPRESSION_ERROR

.. constant:: $http2-connect-error

   CONNECT_ERROR

.. constant:: $http2-enhance-your-calm

   ENHANCE_YOUR_CALM

.. constant:: $http2-inadequate-security

   INADEQUATE_SECURITY

.. constant:: $http2-http-1-1-required

   HTTP_1_1_REQUIRED
