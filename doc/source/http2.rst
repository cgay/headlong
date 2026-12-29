HTTP/2 library
==============

.. current-library:: http2
.. current-module:: http2

The ``http2`` library has the parts of HTTP/2 that don't depend on whether it's used by a client or a
server. So far that is only header compression (HPACK, :rfc:`7541`). The client and server don't
support HTTP/2 yet.

Header compression
------------------

Each side of a connection has an encoder for the header blocks that it sends, and a decoder for those
that it receives. Both remember fields from earlier blocks, so every block on a connection must be
encoded or decoded, in order, even if it isn't needed. An instance can be used by only one thread at a
time.

To encode a header block, call :func:`start-header-block` and then :func:`put-header-field` for each
field.

.. class:: <hpack-error>

   Signalled when a header block is invalid. The connection must then be closed, with the error code
   COMPRESSION_ERROR, because later blocks can't be decoded.

   :superclasses: ``<http-error>``

.. class:: <hpack-decoder>
   :sealed:

   Decodes the header blocks from one connection.

   :superclasses: :drm:`<object>`

.. function:: hpack-decoder-table-size

   Returns the largest size that the encoder may choose for its table of earlier fields, in bytes.

   :signature: hpack-decoder-table-size *decoder* => *size*
   :parameter decoder: An instance of :class:`<hpack-decoder>`.
   :value size: An :drm:`<integer>`. The default is 4096.

.. function:: hpack-decoder-table-size-setter

   Sets the largest size that the encoder may choose for its table. Call this when the other side
   acknowledges a new value for SETTINGS_HEADER_TABLE_SIZE.

   :signature: hpack-decoder-table-size-setter *size* *decoder* => *size*
   :parameter size: An :drm:`<integer>`.
   :parameter decoder: An instance of :class:`<hpack-decoder>`.
   :value size: The same :drm:`<integer>`.

.. function:: decode-header-block

   Decodes a whole header block, and calls a function with each field.

   :signature: decode-header-block *decoder* *data* *bpos* *epos* *receive* #key *maximum-size* => *complete?*
   :parameter decoder: An instance of :class:`<hpack-decoder>`.
   :parameter data: A ``<byte-vector>``. If the block was sent in several frames, their contents must
     be put together first.
   :parameter bpos: The index of the first byte of the block.
   :parameter epos: The index after the last byte of the block.
   :parameter receive: A :drm:`<function>` that is called with the name and the value, which are
     instances of :drm:`<byte-string>`, and a :drm:`<boolean>`. If that is true, the value is
     sensitive, and anything that forwards the field must say so too. The strings must not be
     modified. They aren't checked, and may contain any bytes.
   :parameter #key maximum-size: The largest total size of the fields, or :drm:`#f`, the default, for no
     limit. Each counts as the size of its name and value plus 32 bytes, as for
     SETTINGS_MAX_HEADER_LIST_SIZE.
   :value complete?: A :drm:`<boolean>`. It is :drm:`#f` if the fields were larger than the maximum. The
     function wasn't called for those after that point, but the connection can still be used.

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
   SETTINGS_HEADER_TABLE_SIZE from the other side. That may be very large, so choose a limit for the
   memory to use.

   :signature: hpack-encoder-table-size-setter *size* *encoder* => *size*
   :parameter size: An :drm:`<integer>`.
   :parameter encoder: An instance of :class:`<hpack-encoder>`.
   :value size: The same :drm:`<integer>`.

.. function:: start-header-block

   Must be called at the start of each header block. If the size of the table has changed, this adds
   that to the block.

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
   :parameter #key sensitive?: If true, the value is never put in a table, by this encoder or by
     anything that forwards it, because it may be a secret that is easy to guess. This is always so for
     ``authorization`` and ``proxy-authorization``. The default is :drm:`#f`.
