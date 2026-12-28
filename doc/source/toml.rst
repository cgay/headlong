The toml library
================

A parser for `TOML <https://toml.io>`_ 1.1.0. It doesn't depend on the HTTP libraries.

.. current-library:: toml
.. current-module:: toml

.. code-block:: dylan

   let config = with-open-file (stream = "server.toml")
                  parse-toml(stream)
                end;
   let port = config["listener"][0]["port"];

Parsing
-------

.. function:: parse-toml

   Parses a TOML document.

   :signature: parse-toml *source* => *table* *positions*
   :parameter source: A :drm:`<byte-string>`, or a ``<stream>`` of bytes or characters,
     which is read to its end. The text must be encoded in UTF-8.
   :value table: A :drm:`<string-table>`.
   :value positions: An instance of :class:`<toml-positions>`, for use in messages about
     errors in what the document says.

   Signals :class:`<toml-error>` if the document is invalid.

   Values are represented as follows.

   .. list-table::
      :header-rows: 1

      * - TOML
        - Dylan
      * - String
        - :drm:`<byte-string>`, encoded in UTF-8. Line ends in multi-line strings become
          LF.
      * - Integer
        - :drm:`<integer>`. A number that doesn't fit is an error, and not all 64-bit
          numbers do.
      * - Float
        - :drm:`<double-float>`, the nearest to the number in the document. A number that
          is too large is an error.
      * - Boolean
        - :drm:`<boolean>`
      * - Offset date-time
        - ``<time>``, from the ``time`` library. The offset isn't kept. Digits after the
          microseconds are ignored.
      * - Local date-time
        - :class:`<local-date-time>`
      * - Local date
        - :class:`<local-date>`
      * - Local time
        - :class:`<local-time>`
      * - Array
        - :drm:`<vector>`
      * - Table
        - :drm:`<string-table>`

.. class:: <toml-error>
   :sealed:

   Signalled if a document is invalid. The message says where, and what is wrong.

   :superclasses: ``<simple-error>``

.. function:: toml-error-line

   Returns the number of the line that an error is on.

   :signature: toml-error-line *error* => *line*
   :parameter error: An instance of :class:`<toml-error>`.
   :value line: An :drm:`<integer>`. The first line is 1.

.. function:: toml-error-column

   Returns the position in its line of an error.

   :signature: toml-error-column *error* => *column*
   :parameter error: An instance of :class:`<toml-error>`.
   :value column: An :drm:`<integer>`, which counts characters, not bytes. The first
     is 1.

.. class:: <toml-positions>
   :sealed:

   Records where each key in a document is.

   :superclasses: :drm:`<object>`

.. function:: toml-key-position

   Returns the place at which a key was first given.

   :signature: toml-key-position *positions* *table* *key* => *line* *column*
   :parameter positions: An instance of :class:`<toml-positions>`.
   :parameter table: The table that contains the key. It must be one of the tables that
     :func:`parse-toml` made, not a copy.
   :parameter key: A :drm:`<string>`.
   :value line: An :drm:`<integer>`, or :drm:`#f` if the key isn't in the table.
   :value column: An :drm:`<integer>`, or :drm:`#f` if the key isn't in the table.

Dates and times
---------------

These represent dates and times without a time zone. They can be compared with :drm:`=`,
and ``%s`` in a format string shows them as in TOML.

.. class:: <local-date>
   :sealed:

   A date.

   :superclasses: :drm:`<object>`

.. function:: local-date-year

   :signature: local-date-year *date* => *year*
   :parameter date: An instance of :class:`<local-date>`.
   :value year: An :drm:`<integer>` from 0 to 9999.

.. function:: local-date-month

   :signature: local-date-month *date* => *month*
   :parameter date: An instance of :class:`<local-date>`.
   :value month: An :drm:`<integer>` from 1 to 12.

.. function:: local-date-day

   :signature: local-date-day *date* => *day*
   :parameter date: An instance of :class:`<local-date>`.
   :value day: An :drm:`<integer>` from 1 to 31.

.. class:: <local-time>
   :sealed:

   A time of day.

   :superclasses: :drm:`<object>`

.. function:: local-time-hour

   :signature: local-time-hour *time* => *hour*
   :parameter time: An instance of :class:`<local-time>`.
   :value hour: An :drm:`<integer>` from 0 to 23.

.. function:: local-time-minute

   :signature: local-time-minute *time* => *minute*
   :parameter time: An instance of :class:`<local-time>`.
   :value minute: An :drm:`<integer>` from 0 to 59.

.. function:: local-time-second

   :signature: local-time-second *time* => *second*
   :parameter time: An instance of :class:`<local-time>`.
   :value second: An :drm:`<integer>` from 0 to 60. It is 60 for a leap second.

.. function:: local-time-microsecond

   :signature: local-time-microsecond *time* => *microsecond*
   :parameter time: An instance of :class:`<local-time>`.
   :value microsecond: An :drm:`<integer>` from 0 to 999999.

.. class:: <local-date-time>
   :sealed:

   A date and a time of day.

   :superclasses: :drm:`<object>`

.. function:: local-date-time-date

   :signature: local-date-time-date *date-time* => *date*
   :parameter date-time: An instance of :class:`<local-date-time>`.
   :value date: An instance of :class:`<local-date>`.

.. function:: local-date-time-time

   :signature: local-date-time-time *date-time* => *time*
   :parameter date-time: An instance of :class:`<local-date-time>`.
   :value time: An instance of :class:`<local-time>`.
