Module: http2-internals
Synopsis: The state of a connection and its streams (RFC 9113, sections 5 and 6)

// This does no input itself. One thread at a time, the reader, passes it what has been received.
// In a server it calls back when there is a new request. Otherwise it only changes the state of
// streams.
// Other threads, one for each stream, read bodies and send responses, and wait for the reader to
// change the state if they have to.
//
// The reader never waits for the network. If it did, a client could make it wait for something
// that only the reader can receive. So what it has to send is added to %control, and is sent by
// whichever thread is next able to.
//
// There are two locks. Whoever has %output-lock may send, which can take a long time. %lock is
// held only briefly, and is the only one of the two that may be taken while holding the other.
//
// The body of an exception clause runs before the locks are released, and may use the session. So
// exported functions that can signal errors use call-without-locks.


// How much may be received before the application reads it, at first, for a connection and for
// each stream.
define constant $connection-window :: <integer> = 512 * 1024;
define constant $stream-window :: <integer> = 128 * 1024;

// No more than a window can arrive in each round trip, so if that takes long these are too small
// for large bodies. See grow-windows. This is the most for a stream, and a connection may have
// twice as much. It's less in a server, because that may have many clients, and doesn't trust
// them.
define constant $client-maximum-window :: <integer> = 4 * 1024 * 1024;
define constant $server-maximum-window :: <integer> = 1024 * 1024;

// A client doesn't read the response until it has sent the request, but some servers send it
// while they read the request. If the window became full they would both wait for ever, so while
// a client is sending, it accepts this much more than the window.
define constant $early-response-bytes :: <integer> = 4 * 1024 * 1024;

// The most to keep in one buffer.
define constant $maximum-part :: <integer> = 128 * 1024;

// The windows until something changes them.
define constant $default-window :: <integer> = 65535;

// The most data sent at once, so that streams take turns.
define constant $maximum-write :: <integer> = 65536;

// If this much is waiting to be sent, in addition to responses, the other side is asking for
// replies without reading them.
define constant $maximum-control-bytes :: <integer> = 65536;

// How many streams that were reset are remembered.
define constant $reset-id-count :: <integer> = 128;

define sealed class <http2-session> (<object>)
  // Called with a byte vector and the bounds of what to send. Only one thread calls it at once.
  constant slot %send :: <function>,
    required-init-keyword: send:;
  // In a server, called by the reader with a new stream, and a vector of alternating names and
  // values, or #f if the header fields were too large. In a client this is #f.
  constant slot %receive-request :: false-or(<function>) = #f,
    init-keyword: receive-request:;
  constant slot %maximum-streams :: <integer> = 100,
    init-keyword: maximum-streams:;
  constant slot %maximum-head-bytes :: <integer> = 65536,
    init-keyword: maximum-head-bytes:;

  // These are used only by the reader.
  slot %preface-received? :: <boolean> = #f;
  slot %settings-received? :: <boolean> = #f;
  constant slot %decoder :: <hpack-decoder> = make(<hpack-decoder>);
  // See note-change.
  slot %changed-ids :: type-union(<list>, singleton(#t)) = #();
  // The stream whose header block is being received, or 0, and the block so far.
  slot %block-id :: <integer> = 0;
  slot %block-end-stream? :: <boolean> = #f;
  slot %block-valid? :: <boolean> = #t;
  slot %block-frame-count :: <integer> = 0;
  constant slot %block :: <byte-buffer> = make(<byte-buffer>);

  // These are used only with the output lock.
  constant slot %output-lock :: <simple-lock> = make(<simple-lock>);
  constant slot %encoder :: <hpack-encoder> = make(<hpack-encoder>);
  constant slot %output :: <byte-buffer> = make(<byte-buffer>);
  constant slot %output-block :: <byte-buffer> = make(<byte-buffer>);

  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  // The streams that threads are waiting for. The list itself is never modified.
  slot %waiting :: <list> = #();
  // Notifications of streams that have been released, to use again.
  slot %free-notifications :: <list> = #();
  // Everything to send except header blocks and data.
  constant slot %control :: <byte-buffer> = make(<byte-buffer>);
  // The streams that at least one side hasn't finished with, by id.
  constant slot %streams :: <table> = make(<table>);
  // Streams that were made and haven't been released by the application.
  slot http2-session-active-count :: <integer> = 0;
  // The last stream that the client started.
  slot %last-id :: <integer> = 0;
  // How many streams the other side allows.
  slot %peer-maximum-streams :: <integer> = 100;
  // Streams that were reset before the other side had finished, so it may have sent more. The most
  // recent replace the oldest.
  constant slot %reset-ids :: <simple-object-vector>
    = make(<simple-object-vector>, size: $reset-id-count, fill: 0);
  slot %reset-index :: <integer> = 0;
  slot %send-window :: <integer> = $default-window;
  slot %initial-send-window :: <integer> = $default-window;
  slot %receive-window :: <integer> = $connection-window;
  // What %receive-window is when everything has been read.
  slot %window-size :: <integer> = $connection-window;
  // How much of the window has been read but not given back.
  slot %credit :: <integer> = 0;
  // If the other side changed the size of the encoder's table, the smallest and the latest.
  slot %smallest-table-size :: false-or(<integer>) = #f;
  slot %latest-table-size :: <integer> = $default-table-size;
  // Whether either side has said that there will be no more streams.
  slot http2-session-closing? :: <boolean> = #f;
  slot %goaway-sent? :: <boolean> = #f;
  // Whether nothing more can be received, or nothing more can be sent either.
  slot %input-ended? :: <boolean> = #f;
  slot %failed? :: <boolean> = #f;
end class;

define inline function client-side? (session :: <http2-session>) => (client? :: <boolean>)
  ~session.%receive-request
end function;

define sealed class <http2-stream> (<object>)
  constant slot %session :: <http2-session>,
    required-init-keyword: session:;
  // In a client this is 0 until the header fields are sent, because streams must be started in
  // order.
  slot http2-stream-id :: <integer> = 0,
    init-keyword: id:;

  // The rest are used with the session's lock.
  slot %send-window :: <integer>,
    required-init-keyword: send-window:;
  // What %send-window was at first.
  constant slot %first-send-window :: <integer>,
    required-init-keyword: send-window:;
  slot %receive-window :: <integer> = $stream-window;
  slot %credit :: <integer> = 0;
  // These are for grow-windows: how much has been read since the last time, and whether the
  // application had to wait for any of it.
  slot %window-size :: <integer> = $stream-window;
  slot %read-count :: <integer> = 0;
  slot %waited? :: <boolean> = #f;
  // Made when a thread first waits. Call release-all on this only after releasing the lock. See
  // %changed in <http-server>.
  slot %changed :: false-or(<notification>) = #f;
  // Whether each side has sent everything.
  slot %remote-ended? :: <boolean> = #f;
  slot %local-ended? :: <boolean> = #f;
  slot %reset? :: <boolean> = #f;
  slot %refused? :: <boolean> = #f;
  // Whether the other side doesn't want the rest of what is being sent. What it sent is still
  // good.
  slot %unwanted? :: <boolean> = #f;
  // These are for clients. The fields of the response are #f if they were too large.
  slot %head-received? :: <boolean> = #f;
  slot %fields :: false-or(<sequence>) = #f;
  slot %interim-count :: <integer> = 0;
  slot http2-stream-trailers :: <sequence> = #[];
  slot %received-count :: <integer> = 0;
  slot %expected-count :: false-or(<integer>) = #f;
  // The parts of the body that haven't been read, oldest first, and their total size. The last is
  // %incoming, and those before it are in %full, which is made when it's needed. It would be
  // harder to find memory for one large buffer.
  slot %full :: false-or(<deque>) = #f;
  slot %incoming :: false-or(<byte-buffer>) = #f;
  slot %unread-count :: <integer> = 0;
  // The part that was read last, and one to use again.
  slot %current :: false-or(<byte-buffer>) = #f;
  slot %spare :: false-or(<byte-buffer>) = #f;
  // How much of what hasn't been read has already been added to the windows again.
  slot %early-credit :: <integer> = 0;
end class;

// Whether the other side has sent everything.
define function http2-stream-ended?
    (stream :: <http2-stream>) => (ended? :: <boolean>)
  stream.%remote-ended?
end function;


// --------------------------------------------------------------------------------
// Starting and ending

// Send the settings, which must be before anything else.
define function start-session (session :: <http2-session>) => ()
  with-lock (session.%lock)
    let control = session.%control;
    if (session.client-side?)
      put-string(control, $preface);
    end;
    put-frame-header(control, 18, $settings-frame, 0, 0);
    if (session.client-side?)
      put-setting(control, $enable-push-setting, 0);
    else
      put-setting(control, $maximum-streams-setting, session.%maximum-streams);
    end;
    put-setting(control, $initial-window-setting, $stream-window);
    put-setting(control, $maximum-header-list-setting, session.%maximum-head-bytes);
    // The setting is only for streams.
    put-integer-frame(control, $window-update-frame, 0, $connection-window - $default-window);
  end;
  flush-session(session);
end function;

// Tell the other side that no more streams will be accepted, and why. This doesn't send it: call
// flush-session.
define function close-session (session :: <http2-session>, code :: <integer>) => ()
  with-lock (session.%lock)
    if (~session.%goaway-sent?)
      session.%goaway-sent? := #t;
      session.http2-session-closing? := #t;
      put-frame-header(session.%control, 8, $goaway-frame, 0, 0);
      // The last stream that the other side started. Servers don't start any.
      put-uint(session.%control, if (session.client-side?) 0 else session.%last-id end, 4);
      put-uint(session.%control, code, 4);
    end;
  end;
end function;

// Call this when nothing more can be received. Responses can still be sent, but not if that means
// waiting for the other side.
define function end-session-input (session :: <http2-session>) => ()
  with-lock (session.%lock)
    session.%input-ended? := #t;
  end;
  wake-streams(session);
end function;

// Call this when nothing more can be received or sent. Any thread that uses a stream gets an
// error.
define function fail-session (session :: <http2-session>) => ()
  with-lock (session.%lock)
    session.%input-ended? := #t;
    session.%failed? := #t;
  end;
  wake-streams(session);
end function;

// Call `fn` and return up to three values. If there is an error, signal it only after `fn` has
// been left, and has released its locks.
define function call-without-locks (fn :: <function>) => (value1, value2, value3)
  let problem = #f;
  let (value1, value2, value3)
    = block ()
        fn()
      exception (err :: <error>)
        problem := err;
        values(#f, #f, #f)
      end;
  if (problem)
    error(problem);
  end;
  values(value1, value2, value3)
end function;

// Used only by the reader. These are the ids of streams that have changed since
// process-session-input was called, or #t for all of them. Threads are woken only at the end of
// that, because the head and the body of a response often arrive together. An id may be there more
// than once. Looking for it further back would be slow if the other side sent many small frames.
define function note-change
    (session :: <http2-session>, id :: type-union(<integer>, singleton(#t))) => ()
  let changed = session.%changed-ids;
  if (id == #t)
    session.%changed-ids := #t;
  elseif (changed ~== #t & (changed == #() | changed.head ~== id))
    session.%changed-ids := pair(id, changed);
  end;
end function;

define function wake-changed-streams (session :: <http2-session>) => ()
  let changed = session.%changed-ids;
  session.%changed-ids := #();
  if (changed == #t)
    wake-streams(session);
  else
    for (id :: <integer> in changed)
      wake-stream(session, id);
    end;
  end;
end function;

// Return the streams that threads are waiting for. The lock is needed although the list is never
// modified. Without it, some processors may show this thread a new pair in the list before what
// another thread has just stored in that pair.
define function waiting-streams (session :: <http2-session>) => (streams :: <list>)
  with-lock (session.%lock)
    session.%waiting
  end
end function;

// Wake the threads that are waiting for any stream. Call this and wake-stream after releasing the
// lock.
define function wake-streams (session :: <http2-session>) => ()
  for (stream :: <http2-stream> in session.waiting-streams)
    release-all(stream.%changed);
  end;
end function;

// Wake only those that are waiting for one stream, because there may be many others.
define function wake-stream (session :: <http2-session>, id :: <integer>) => ()
  for (stream :: <http2-stream> in session.waiting-streams)
    if (stream.http2-stream-id == id)
      release-all(stream.%changed);
    end;
  end;
end function;


// --------------------------------------------------------------------------------
// Sending

// Whether there is anything for flush-session to send.
define inline function session-output-waiting?
    (session :: <http2-session>) => (waiting? :: <boolean>)
  // This doesn't use the lock, so it might not notice what another thread has just added. That
  // thread sends it.
  session.%control.byte-buffer-count > 0 & ~session.%failed?
end function;

// Like session-output-waiting?, but notices everything.
define function output-waiting? (session :: <http2-session>) => (waiting? :: <boolean>)
  with-lock (session.%lock)
    session-output-waiting?(session)
  end
end function;

// Send what has been added by the reader and by threads that read bodies, unless another thread is
// sending. In that case the other thread calls this afterward, so nothing is left behind.
define function flush-session (session :: <http2-session>) => ()
  if (session-output-waiting?(session))
    flush-all(session);
  end;
end function;

// Another thread that has something to send leaves it to the one that has the output lock. So call
// this after releasing that lock.
define function flush-all (session :: <http2-session>) => ()
  local method flush ()
          block ()
            session.%output.byte-buffer-count := 0;
            with-lock (session.%lock)
              take-control(session);
            end;
            send-output(session);
          cleanup
            release(session.%output-lock);
          end;
        end;
  while (output-waiting?(session) & wait-for(session.%output-lock, timeout: 0))
    call-without-locks(flush);
  end;
end function;

// Move the control frames to the output. Both locks must be held.
define function take-control (session :: <http2-session>) => ()
  let control = session.%control;
  put-bytes(session.%output, control.byte-buffer-bytes, 0, control.byte-buffer-count);
  control.byte-buffer-count := 0;
end function;

// The output lock must be held.
define function send-output (session :: <http2-session>) => ()
  let output = session.%output;
  if (output.byte-buffer-count > 0)
    let done? = #f;
    block ()
      session.%send(output.byte-buffer-bytes, 0, output.byte-buffer-count);
      done? := #t;
    cleanup
      if (~done?)
        // Part of a frame may have been sent.
        fail-session(session);
      end;
    end;
  end;
end function;

define function stream-error (stream :: <http2-stream>) => (will-never-return :: <bottom>)
  error(make(<http2-stream-error>,
             refused?: stream.%refused?,
             format-string: if (stream.%refused?)
                              "the request was refused"
                            elseif (stream.%reset? | stream.%unwanted?)
                              "the stream was reset"
                            else
                              "the connection was closed"
                            end));
end function;

// Send header fields and data. Either may be left out. `put-fields` is called with a function to
// be called with the name and value of each field. If `end?` is true this is all there is.
//
// The timeout is for each time that this has to wait for the other side to accept more data.
define function write-stream
    (stream :: <http2-stream>, put-fields :: false-or(<function>), data :: <bytes>,
     bpos :: <integer>, epos :: <integer>, end? :: <boolean>,
     #key timeout :: false-or(<real>))
 => ()
  iterate loop (bpos :: <integer> = bpos, put-fields :: false-or(<function>) = put-fields)
    // Don't make the fields wait.
    let count :: <integer>
      = call-without-locks(method ()
                             reserve-window(stream, epos - bpos, ~put-fields, timeout)
                           end);
    let next = bpos + count;
    let last? = end? & next == epos;
    if (put-fields | count > 0 | last?)
      call-without-locks(method ()
                           write-frames(stream, put-fields, data, bpos, next, last?);
                         end);
      flush-all(stream.%session);
    end;
    if (next < epos)
      loop(next, #f);
    end;
  end;
end function;

// How much data write-stream could send now without waiting.
define function http2-stream-window (stream :: <http2-stream>) => (nbytes :: <integer>)
  let session = stream.%session;
  with-lock (session.%lock)
    max(0, min(stream.%send-window, session.%send-window))
  end
end function;

// Return how much data can be sent now, up to `wanted`, and take that from the windows. Returns 0
// if there is no space and `wait?` is false.
define function reserve-window
    (stream :: <http2-stream>, wanted :: <integer>, wait? :: <boolean>,
     timeout :: false-or(<real>))
 => (count :: <integer>)
  if (wanted == 0)
    0
  else
    let session = stream.%session;
    let deadline = timeout-deadline(timeout);
    with-lock (session.%lock)
      iterate loop ()
        if (stream.unwritable?)
          stream-error(stream);
        end;
        let count = min(wanted, $maximum-write, stream.%send-window, session.%send-window);
        if (count > 0)
          stream.%send-window := stream.%send-window - count;
          session.%send-window := session.%send-window - count;
          count
        elseif (~wait?)
          0
        else
          wait-for-change(stream, deadline, "the client didn't accept more data in time");
          loop()
        end
      end
    end
  end
end function;

// The lock must be held.
define inline function unwritable? (stream :: <http2-stream>) => (unwritable? :: <boolean>)
  stream.%reset? | stream.%unwanted? | stream.%session.%failed?
end function;

define function now-milliseconds () => (milliseconds :: <integer>)
  floor/(monotonic-nanoseconds(), 1000000)
end function;

define function timeout-deadline
    (timeout :: false-or(<real>)) => (deadline :: false-or(<integer>))
  timeout & now-milliseconds() + ceiling(timeout * 1000)
end function;

// The lock must be held.
define function find-notification
    (session :: <http2-session>) => (notification :: <notification>)
  let free = session.%free-notifications;
  if (free == #())
    make(<notification>, lock: session.%lock)
  else
    session.%free-notifications := free.tail;
    free.head
  end
end function;

// Wait for the reader to do something. The lock must be held.
define function wait-for-change
    (stream :: <http2-stream>, deadline :: false-or(<integer>), message :: <string>) => ()
  let session = stream.%session;
  if (session.%input-ended?)
    stream-error(stream);
  end;
  let remaining = deadline & deadline - now-milliseconds();
  if (remaining & remaining <= 0)
    error(make(<socket-timeout-error>, format-string: message));
  end;
  let changed = stream.%changed | (stream.%changed := find-notification(session));
  session.%waiting := pair(stream, session.%waiting);
  if (remaining)
    wait-with-timeout(changed, remaining / 1000.0d0);
  else
    wait-for(changed);
  end;
  session.%waiting := remove(session.%waiting, stream, count: 1);
end function;

define function write-frames
    (stream :: <http2-stream>, put-fields :: false-or(<function>), data :: <bytes>,
     bpos :: <integer>, epos :: <integer>, end? :: <boolean>)
 => ()
  let session = stream.%session;
  let output = session.%output;
  with-lock (session.%output-lock)
    output.byte-buffer-count := 0;
    with-lock (session.%lock)
      if (stream.http2-stream-id == 0 & session.http2-session-closing?)
        stream.%refused? := #t;
        stream.%reset? := #t;
      end;
      if (stream.unwritable?)
        // The other side doesn't know about the data, so another stream can use the window.
        session.%send-window := session.%send-window + (epos - bpos);
        stream-error(stream);
      end;
      if (stream.http2-stream-id == 0)
        number-stream(stream);
      end;
      take-control(session);
      if (put-fields)
        update-table-size(session);
      end;
      if (end?)
        stream.%local-ended? := #t;
        forget-if-ended(stream);
      end;
    end;
    let id = stream.http2-stream-id;
    if (put-fields)
      let encoder = session.%encoder;
      let header-block = session.%output-block;
      header-block.byte-buffer-count := 0;
      start-header-block(encoder, header-block);
      put-fields(method (name :: <byte-string>, value :: <byte-string>)
                   put-header-field(encoder, header-block, name, value);
                 end);
      put-header-frames(output, id, header-block, end? & bpos == epos);
    end;
    if (bpos < epos | (end? & ~put-fields))
      put-data-frames(output, id, data, bpos, epos, end?);
    end;
    send-output(session);
  end;
end function;

// Give a client's stream the next number. Both locks must be held.
define function number-stream (stream :: <http2-stream>) => ()
  let session = stream.%session;
  let id = if (session.%last-id == 0) 1 else session.%last-id + 2 end;
  session.%last-id := id;
  stream.http2-stream-id := id;
  session.%streams[id] := stream;
  // The setting may have changed since the stream was made.
  stream.%send-window
    := stream.%send-window + session.%initial-send-window - stream.%first-send-window;
end function;

// Both locks must be held. A larger table than the default isn't worth the memory.
define function update-table-size (session :: <http2-session>) => ()
  let smallest = session.%smallest-table-size;
  if (smallest)
    let encoder = session.%encoder;
    hpack-encoder-table-size(encoder) := min(smallest, $default-table-size);
    hpack-encoder-table-size(encoder) := min(session.%latest-table-size, $default-table-size);
    session.%smallest-table-size := #f;
  end;
end function;


// --------------------------------------------------------------------------------
// Streams. The functions in this section with names that don't end in "-stream" must be called
// with the lock held.

define function forget-if-ended (stream :: <http2-stream>) => ()
  if (stream.%remote-ended? & stream.%local-ended?)
    remove-key!(stream.%session.%streams, stream.http2-stream-id);
  end;
end function;

define function remember-reset (session :: <http2-session>, id :: <integer>) => ()
  session.%reset-ids[session.%reset-index] := id;
  session.%reset-index := modulo(session.%reset-index + 1, $reset-id-count);
end function;

define function recently-reset? (session :: <http2-session>, id :: <integer>) => (_ :: <boolean>)
  member?(id, session.%reset-ids)
end function;

define function put-reset
    (session :: <http2-session>, id :: <integer>, code :: <integer>) => ()
  put-integer-frame(session.%control, $rst-stream-frame, id, code);
end function;

// Neither side can use the stream after this.
define function abandon (stream :: <http2-stream>) => ()
  let session = stream.%session;
  stream.%reset? := #t;
  remove-key!(session.%streams, stream.http2-stream-id);
  discard-incoming(stream);
end function;

// Nobody will read what has been received, so let the other side send that much more.
define function discard-incoming (stream :: <http2-stream>) => ()
  if (stream.%unread-count > 0)
    add-credit(stream.%session, stream.%unread-count - stream.%early-credit);
    stream.%early-credit := 0;
    stream.%unread-count := 0;
    stream.%full := #f;
    stream.%incoming := #f;
  end;
end function;

define function abandon-with-reset (stream :: <http2-stream>, code :: <integer>) => ()
  let session = stream.%session;
  if (~stream.%remote-ended?)
    remember-reset(session, stream.http2-stream-id);
  end;
  put-reset(session, stream.http2-stream-id, code);
  abandon(stream);
end function;

// Let the other side send this much more on the connection.
define function add-credit (session :: <http2-session>, count :: <integer>) => ()
  let credit = session.%credit + count;
  if (credit >= ash(session.%window-size, -1))
    put-integer-frame(session.%control, $window-update-frame, 0, credit);
    session.%receive-window := session.%receive-window + credit;
    credit := 0;
  end;
  session.%credit := credit;
end function;

define function add-stream-credit (stream :: <http2-stream>, count :: <integer>) => ()
  let credit = stream.%credit + count;
  if (credit >= ash(stream.%window-size, -1) & ~stream.%remote-ended? & ~stream.%reset?)
    put-integer-frame(stream.%session.%control, $window-update-frame, stream.http2-stream-id,
                      credit);
    stream.%receive-window := stream.%receive-window + credit;
    credit := 0;
  end;
  stream.%credit := credit;
end function;

// Called when the application has read `count` bytes. If it reads faster than the body arrives,
// the window may be what limits that, so double it each time that much has been read. If the
// application is the slower one, a larger window would only use more memory. The lock must be
// held.
define function grow-windows (stream :: <http2-stream>, count :: <integer>) => ()
  stream.%read-count := stream.%read-count + count;
  let size = stream.%window-size;
  if (stream.%read-count >= size)
    let session = stream.%session;
    let maximum = if (session.client-side?)
                    $client-maximum-window
                  else
                    $server-maximum-window
                  end;
    if (stream.%waited? & size < maximum & ~stream.%remote-ended?)
      let new-size = min(2 * size, maximum);
      stream.%window-size := new-size;
      add-stream-credit(stream, new-size - size);
      let session-size = session.%window-size;
      if (session-size < 2 * new-size)
        session.%window-size := 2 * new-size;
        add-credit(session, 2 * new-size - session-size);
      end;
    end;
    stream.%read-count := 0;
    stream.%waited? := #f;
  end;
end function;

// The largest number that a client may use.
define constant $maximum-id :: <integer> = ash(1, 31) - 1;

// Make a stream for a request from a client. Returns #f if there can't be any more, either now
// or, if http2-session-closing? is true, ever.
define function open-stream
    (session :: <http2-session>) => (stream :: false-or(<http2-stream>))
  with-lock (session.%lock)
    if (session.%last-id + 2 * session.http2-session-active-count >= $maximum-id - 2)
      session.http2-session-closing? := #t;
    end;
    if (~session.http2-session-closing?
          & ~session.%input-ended?
          & session.http2-session-active-count < session.%peer-maximum-streams)
      session.http2-session-active-count := session.http2-session-active-count + 1;
      make(<http2-stream>, session: session, send-window: session.%initial-send-window)
    end
  end
end function;

// Wait for the header fields of the response, not including those of any interim response. Returns
// #f if they were too large.
define function read-stream-fields
    (stream :: <http2-stream>, #key timeout :: false-or(<real>))
 => (fields :: false-or(<sequence>))
  let session = stream.%session;
  let deadline = timeout-deadline(timeout);
  local method wait ()
          with-lock (session.%lock)
            iterate loop ()
              if (stream.%head-received?)
                stream.%fields
              elseif (stream.%reset? | session.%failed?)
                stream-error(stream);
              else
                wait-for-change(stream, deadline, "the response didn't arrive in time");
                loop()
              end
            end
          end
        end;
  let fields = call-without-locks(wait);
  flush-session(session);
  fields
end function;

// Whether read-stream-fields would return without waiting.
define function http2-stream-fields-received?
    (stream :: <http2-stream>) => (received? :: <boolean>)
  stream.%head-received?
end function;

// Whether read-stream would return without waiting.
define function stream-bytes-available?
    (stream :: <http2-stream>) => (available? :: <boolean>)
  with-lock (stream.%session.%lock)
    stream.%unread-count > 0 | stream.%remote-ended? | stream.%reset?
      | stream.%session.%input-ended?
  end
end function;

// End a stream early, unless both sides have already finished with it. The rest of the body is
// discarded either way.
define function reset-stream (stream :: <http2-stream>, code :: <integer>) => ()
  with-lock (stream.%session.%lock)
    finish(stream, code);
  end;
end function;

// The lock must be held.
define function finish (stream :: <http2-stream>, code :: <integer>) => ()
  if (stream.http2-stream-id == 0)
    stream.%reset? := #t;       // The other side doesn't know about it.
  elseif (~stream.%reset? & ~(stream.%remote-ended? & stream.%local-ended?))
    abandon-with-reset(stream, code);
  else
    discard-incoming(stream);
  end;
end function;

// Call this once for each stream, when the application won't use it again. It does what
// reset-stream does, so call flush-session afterward. Until it's called the stream counts toward
// a limit, even if the other side reset it. Otherwise the other side could make any amount of
// work by starting streams and resetting them at once. Returns how many others there are.
define function release-stream
    (stream :: <http2-stream>, code :: <integer>) => (active-count :: <integer>)
  let session = stream.%session;
  with-lock (session.%lock)
    finish(stream, code);
    if (stream.%changed)
      // Don't clear the slot, because the reader may be about to use it. If another stream has the
      // notification by then, the thread waiting for that finds that nothing has changed.
      session.%free-notifications := pair(stream.%changed, session.%free-notifications);
    end;
    session.http2-session-active-count := session.http2-session-active-count - 1
  end
end function;

// Say how long the body should be. Returns #f if it has already ended, and wasn't.
define function expect-stream-bytes
    (stream :: <http2-stream>, count :: <integer>) => (ok? :: <boolean>)
  with-lock (stream.%session.%lock)
    stream.%expected-count := count;
    ~stream.%remote-ended? | stream.%received-count == count
  end
end function;

// Wait for more of the body, and return where it is. That is valid until the next call. The range
// is empty only at the end of the body.
define function read-stream
    (stream :: <http2-stream>, #key timeout :: false-or(<real>))
 => (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>, last? :: <boolean>)
  let (buffer, last?)
    = call-without-locks(curry(next-buffer, stream, timeout-deadline(timeout)));
  flush-session(stream.%session);
  if (buffer)
    values(buffer.byte-buffer-bytes, 0, buffer.byte-buffer-count, last?)
  else
    values($no-bytes, 0, 0, #t)
  end
end function;

// Make the oldest part that hasn't been read the current one, and return it. There must be one.
// The lock must be held.
define function take-oldest-part (stream :: <http2-stream>) => (part :: <byte-buffer>)
  let old = stream.%current;
  if (old)
    old.byte-buffer-count := 0;
    stream.%spare := old;
  end;
  let full = stream.%full;
  stream.%current := if (full & ~empty?(full))
                       pop(full)
                     else
                       let incoming = stream.%incoming;
                       stream.%incoming := #f;
                       incoming
                     end
end function;

// Add to the parts that haven't been read. The lock must be held.
define function add-incoming
    (stream :: <http2-stream>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => ()
  let nbytes = epos - bpos;
  let incoming = stream.%incoming;
  if (incoming & incoming.byte-buffer-count + nbytes > $maximum-part)
    push-last(stream.%full | (stream.%full := make(<deque>)), incoming);
    incoming := #f;
  end;
  if (~incoming)
    // This is often the whole body. If not the buffer grows.
    incoming := stream.%spare | make(<byte-buffer>, size: nbytes);
    stream.%spare := #f;
    stream.%incoming := incoming;
  end;
  put-bytes(incoming, data, bpos, epos);
  stream.%unread-count := stream.%unread-count + nbytes;
end function;

// Return the next part of the body, or #f if it has ended, and whether that is all of it.
define function next-buffer
    (stream :: <http2-stream>, deadline :: false-or(<integer>))
 => (buffer :: false-or(<byte-buffer>), last? :: <boolean>)
  let session = stream.%session;
  with-lock (session.%lock)
    iterate loop ()
      if (stream.%reset? | (session.%failed? & ~stream.%remote-ended?))
        stream-error(stream);
      elseif (stream.%unread-count > 0)
        let next = take-oldest-part(stream);
        let count = next.byte-buffer-count;
        stream.%unread-count := stream.%unread-count - count;
        let early = min(count, stream.%early-credit);
        stream.%early-credit := stream.%early-credit - early;
        let credit = count - early;
        add-credit(session, credit);
        add-stream-credit(stream, credit);
        grow-windows(stream, count);
        values(next, stream.%remote-ended? & stream.%unread-count == 0)
      elseif (stream.%remote-ended?)
        values(#f, #t)
      else
        // Waiting for the start doesn't say anything about the window.
        if (stream.%received-count > 0)
          stream.%waited? := #t;
        end;
        wait-for-change(stream, deadline, "the body didn't arrive in time");
        loop()
      end
    end
  end
end function;

define constant $no-bytes :: <byte-vector> = make(<byte-vector>, size: 0);


// --------------------------------------------------------------------------------
// Receiving

// Handle all the complete frames in a range of bytes. Returns the index of the first byte that
// wasn't used. That, and what follows it, must be passed again with more. Signals <http2-error>
// if the connection must be closed.
define function process-session-input
    (session :: <http2-session>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (next :: <integer>)
  call-without-locks(method ()
                       block ()
                         process-frames(session, data, bpos, epos)
                       cleanup
                         wake-changed-streams(session);
                       end
                     end)
end function;

define function process-frames
    (session :: <http2-session>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (next :: <integer>)
  iterate loop (pos :: <integer> = bpos)
    if (~session.%preface-received? & ~session.client-side?)
      let count = min($preface.size, epos - pos);
      for (i :: <integer> from 0 below count)
        if (data[pos + i] ~== as(<integer>, $preface[i]))
          connection-error($http2-protocol-error, "the connection doesn't start as it should");
        end;
      end;
      if (count == $preface.size)
        session.%preface-received? := #t;
        loop(pos + count)
      else
        pos
      end
    elseif (epos - pos < $frame-header-bytes)
      pos
    else
      let nbytes = get-integer(data, pos, 3);
      let start = pos + $frame-header-bytes;
      let next = start + nbytes;
      if (nbytes > $maximum-payload)
        connection-error($http2-frame-size-error, "a frame is larger than %d bytes",
                         $maximum-payload);
      end;
      if (next <= epos)
        process-frame(session, data[pos + 3], data[pos + 4], get-stream-id(data, pos + 5),
                      data, start, next);
        if (session.%control.byte-buffer-count > $maximum-control-bytes)
          connection-error($http2-enhance-your-calm, "too many frames that need replies");
        end;
        loop(next)
      else
        pos
      end
    end
  end
end function;

define function process-frame
    (session :: <http2-session>, type :: <integer>, flags :: <integer>, id :: <integer>,
     data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => ()
  let nbytes = epos - bpos;
  local
    method check-size (expected :: <integer>)
      if (nbytes ~== expected)
        connection-error($http2-frame-size-error, "a frame of type %d has the wrong size", type);
      end;
    end,
    // Whether the frame should be for a stream or for the connection.
    method check-id (stream? :: <boolean>)
      if (stream? == (id == 0))
        connection-error($http2-protocol-error, "a frame of type %d has the wrong stream", type);
      end;
    end;
  if (~session.%settings-received? & type ~== $settings-frame)
    connection-error($http2-protocol-error, "the first frame isn't SETTINGS");
  end;
  if (session.%block-id ~== 0
        & ~(type == $continuation-frame & id == session.%block-id))
    connection-error($http2-protocol-error, "a header block isn't complete");
  end;
  select (type)
    $data-frame =>
      check-id(#t);
      receive-data(session, flags, id, data, bpos, epos);
    $headers-frame =>
      check-id(#t);
      receive-headers(session, flags, id, data, bpos, epos);
    $continuation-frame =>
      if (session.%block-id == 0)
        connection-error($http2-protocol-error, "CONTINUATION without HEADERS");
      end;
      receive-header-block(session, flags, data, bpos, epos);
    $priority-frame =>
      check-id(#t);
      receive-priority(session, id, data, bpos, epos);
    $rst-stream-frame =>
      check-id(#t);
      check-size(4);
      receive-reset(session, id, get-integer(data, bpos, 4));
    $settings-frame =>
      check-id(#f);
      receive-settings(session, flags, data, bpos, epos);
    $push-promise-frame =>
      connection-error($http2-protocol-error, "PUSH_PROMISE isn't allowed");
    $ping-frame =>
      check-id(#f);
      check-size(8);
      if (~flag-set?(flags, $ack-flag))
        with-lock (session.%lock)
          put-frame-header(session.%control, 8, $ping-frame, $ack-flag, 0);
          put-bytes(session.%control, data, bpos, epos);
        end;
      end;
    $goaway-frame =>
      check-id(#f);
      if (nbytes < 8)
        check-size(8);
      end;
      receive-goaway(session, get-stream-id(data, bpos));
    $window-update-frame =>
      check-size(4);
      receive-window-update(session, id, get-stream-id(data, bpos));
    otherwise =>
      #f;                       // An extension. These must be ignored.
  end select;
end function;

// Any streams after `last-id` were ignored, if this is a client.
define function receive-goaway (session :: <http2-session>, last-id :: <integer>) => ()
  with-lock (session.%lock)
    session.http2-session-closing? := #t;
    if (session.client-side?)
      let ignored = choose(method (stream) stream.http2-stream-id > last-id end,
                           as(<list>, session.%streams));
      for (stream in ignored)
        stream.%refused? := #t;
        abandon(stream);
      end;
    end;
  end;
  note-change(session, #t);
end function;

// Only the client starts streams, and those have odd numbers.
define function check-not-idle (session :: <http2-session>, id :: <integer>) => ()
  if (even?(id) | id > session.%last-id)
    connection-error($http2-protocol-error, "a frame is for a stream that wasn't started");
  end;
end function;

// Return the bounds of what is in a frame, without any padding.
define function remove-padding
    (flags :: <integer>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (bpos :: <integer>, epos :: <integer>)
  if (flag-set?(flags, $padded-flag))
    if (bpos == epos)
      connection-error($http2-frame-size-error, "a frame is too small for its padding");
    end;
    let padding :: <integer> = data[bpos];
    if (padding >= epos - bpos)
      connection-error($http2-protocol-error, "a frame is too small for its padding");
    end;
    values(bpos + 1, epos - padding)
  else
    values(bpos, epos)
  end
end function;

define function receive-data
    (session :: <http2-session>, flags :: <integer>, id :: <integer>, data :: <byte-vector>,
     bpos :: <integer>, epos :: <integer>)
 => ()
  check-not-idle(session, id);
  // The padding counts too.
  let total = epos - bpos;
  let (bpos, epos) = remove-padding(flags, data, bpos, epos);
  let count = epos - bpos;
  with-lock (session.%lock)
    if (total > session.%receive-window)
      connection-error($http2-flow-control-error, "more data than the window allows");
    end;
    session.%receive-window := session.%receive-window - total;
    let stream = element(session.%streams, id, default: #f);
    let problem = case
                    ~stream =>
                      if (~recently-reset?(session, id))
                        put-reset(session, id, $http2-stream-closed);
                      end;
                      #t;
                    stream.%remote-ended? =>
                      abandon-with-reset(stream, $http2-stream-closed);
                      #t;
                    session.client-side? & ~stream.%head-received? =>
                      abandon-with-reset(stream, $http2-protocol-error);
                      #t;
                    total > stream.%receive-window =>
                      abandon-with-reset(stream, $http2-flow-control-error);
                      #t;
                    otherwise =>
                      stream.%received-count := stream.%received-count + count;
                      if (flag-set?(flags, $end-stream-flag))
                        ~end-body(stream)
                      else
                        ~check-body-count(stream, \<=)
                      end;
                  end case;
    if (problem)
      add-credit(session, total);
    else
      stream.%receive-window := stream.%receive-window - total;
      if (total > count)
        add-credit(session, total - count);
        add-stream-credit(stream, total - count);
      end;
      if (count > 0)
        add-incoming(stream, data, bpos, epos);
        if (session.client-side? & ~stream.%local-ended?
              & stream.%unread-count <= $early-response-bytes)
          stream.%early-credit := stream.%early-credit + count;
          add-credit(session, count);
          add-stream-credit(stream, count);
        end;
      end;
    end;
  end;
  note-change(session, id);
end function;

// Compare how much of the body there is with how much there should be. If it's wrong, reset the
// stream and return #f. The lock must be held for this and the next function.
define function check-body-count
    (stream :: <http2-stream>, compare :: <function>) => (ok? :: <boolean>)
  let expected = stream.%expected-count;
  let ok? = ~expected | compare(stream.%received-count, expected);
  if (~ok?)
    abandon-with-reset(stream, $http2-protocol-error);
  end;
  ok?
end function;

define function end-body (stream :: <http2-stream>) => (ok? :: <boolean>)
  if (check-body-count(stream, \==))
    stream.%remote-ended? := #t;
    forget-if-ended(stream);
    #t
  end
end function;

define function receive-headers
    (session :: <http2-session>, flags :: <integer>, id :: <integer>, data :: <byte-vector>,
     bpos :: <integer>, epos :: <integer>)
 => ()
  if (even?(id))
    connection-error($http2-protocol-error, "a stream that a client starts has an odd number");
  end;
  if (session.client-side?)
    check-not-idle(session, id);
  end;
  let (bpos, epos) = remove-padding(flags, data, bpos, epos);
  session.%block-valid? := #t;
  if (flag-set?(flags, $priority-flag))
    if (epos - bpos < 5)
      connection-error($http2-frame-size-error, "HEADERS is too small for its priority");
    end;
    // Priorities are otherwise ignored.
    session.%block-valid? := get-stream-id(data, bpos) ~== id;
    bpos := bpos + 5;
  end;
  session.%block-id := id;
  session.%block-end-stream? := flag-set?(flags, $end-stream-flag);
  session.%block-frame-count := 0;
  session.%block.byte-buffer-count := 0;
  receive-header-block(session, flags, data, bpos, epos);
end function;

define function receive-header-block
    (session :: <http2-session>, flags :: <integer>, data :: <byte-vector>, bpos :: <integer>,
     epos :: <integer>)
 => ()
  let header-block = session.%block;
  put-bytes(header-block, data, bpos, epos);
  session.%block-frame-count := session.%block-frame-count + 1;
  // Frames may be empty, so limit how many there are too.
  if (header-block.byte-buffer-count > session.%maximum-head-bytes
        | session.%block-frame-count > 100)
    connection-error($http2-enhance-your-calm, "a header block is too large");
  end;
  if (flag-set?(flags, $end-headers-flag))
    let id = session.%block-id;
    session.%block-id := 0;
    let fields = make(<stretchy-vector>);
    let complete? = block ()
                      decode-header-block(session.%decoder, header-block.byte-buffer-bytes, 0,
                                          header-block.byte-buffer-count,
                                          method (name, value, sensitive?)
                                            add!(fields, name);
                                            add!(fields, value);
                                          end,
                                          maximum-size: session.%maximum-head-bytes)
                    exception (err :: <hpack-error>)
                      connection-error($http2-compression-error, "%s", err);
                    end;
    let stream = with-lock (session.%lock)
                   if (id > session.%last-id)
                     start-stream(session, id)
                   elseif (session.client-side?)
                     receive-response-fields(session, id, fields, complete?);
                     #f
                   else
                     receive-trailers(session, id, fields);
                     #f
                   end
                 end;
    if (stream)
      session.%receive-request(stream, complete? & fields);
    else
      note-change(session, id);
    end;
  end;
end function;

// Returns #f if the stream is refused. The lock must be held.
define function start-stream
    (session :: <http2-session>, id :: <integer>) => (stream :: false-or(<http2-stream>))
  session.%last-id := id;
  let maximum = session.%maximum-streams;
  let code = case
               ~session.%block-valid? =>
                 $http2-protocol-error;
               session.%goaway-sent?
                 | session.%streams.size >= maximum
                 // A response may have been sent some time before the stream is released.
                 | session.http2-session-active-count >= 2 * maximum =>
                 $http2-refused-stream;
               otherwise =>
                 #f;
             end;
  if (code)
    remember-reset(session, id);
    put-reset(session, id, code);
    #f
  else
    let stream = make(<http2-stream>,
                      session: session, id: id, send-window: session.%initial-send-window);
    stream.%remote-ended? := session.%block-end-stream?;
    session.%streams[id] := stream;
    session.http2-session-active-count := session.http2-session-active-count + 1;
    stream
  end
end function;

// Handle header fields in a client. The lock must be held.
define function receive-response-fields
    (session :: <http2-session>, id :: <integer>, fields :: <sequence>, complete? :: <boolean>)
 => ()
  let stream = element(session.%streams, id, default: #f);
  if (~stream)
    #f                          // It was reset, and this was already on its way.
  elseif (stream.%head-received?)
    receive-trailers(session, id, fields);
    if (complete? & ~stream.%reset?)
      stream.http2-stream-trailers := fields;
    end;
  else
    // This must be first.
    let status = fields.size > 1 & fields[0] = ":status" & fields[1];
    let interim? = status & status.size == 3 & status[0] == '1';
    if (interim?)
      stream.%interim-count := stream.%interim-count + 1;
    end;
    if (~session.%block-valid?
          | (interim?
               & (session.%block-end-stream? | stream.%interim-count > $maximum-interim-count)))
      abandon-with-reset(stream, $http2-protocol-error);
    elseif (~interim?)
      stream.%head-received? := #t;
      stream.%fields := complete? & fields;
      if (session.%block-end-stream?)
        end-body(stream);
      end;
    end;
  end;
end function;

define constant $maximum-interim-count :: <integer> = 100;

// Handle header fields that aren't at the start of a stream. A server ignores the fields
// themselves, as it does those after a chunked body. The lock must be held.
define function receive-trailers
    (session :: <http2-session>, id :: <integer>, fields :: <sequence>) => ()
  let stream = element(session.%streams, id, default: #f);
  if (stream)
    if (stream.%remote-ended?)
      abandon-with-reset(stream, $http2-stream-closed);
    elseif (~session.%block-end-stream?
              | ~session.%block-valid?
              | any?(method (string) ~empty?(string) & string[0] == ':' end,
                     map(curry(element, fields), range(from: 0, below: fields.size, by: 2))))
      abandon-with-reset(stream, $http2-protocol-error);
    else
      end-body(stream);
    end;
  elseif (~recently-reset?(session, id))
    connection-error($http2-stream-closed, "HEADERS for a stream that is closed");
  end;
end function;

define function receive-priority
    (session :: <http2-session>, id :: <integer>, data :: <byte-vector>, bpos :: <integer>,
     epos :: <integer>)
 => ()
  let code = case
               epos - bpos ~== 5 => $http2-frame-size-error;
               get-stream-id(data, bpos) == id => $http2-protocol-error;
               otherwise => #f;
             end;
  if (code)
    if (even?(id) | id > session.%last-id)
      connection-error(code, "invalid PRIORITY");
    end;
    with-lock (session.%lock)
      let stream = element(session.%streams, id, default: #f);
      if (stream)
        abandon-with-reset(stream, code);
      elseif (~recently-reset?(session, id))
        // Both sides have finished with it, but this is an error at any time.
        put-reset(session, id, code);
      end;
    end;
    note-change(session, id);
  end;
end function;

define function receive-reset
    (session :: <http2-session>, id :: <integer>, code :: <integer>) => ()
  check-not-idle(session, id);
  with-lock (session.%lock)
    let stream = element(session.%streams, id, default: #f);
    if (stream)
      if (session.client-side? & stream.%remote-ended?)
        // The whole response arrived before the end of the request (section 8.1).
        stream.%unwanted? := #t;
        stream.%local-ended? := #t;
        forget-if-ended(stream);
      else
        stream.%refused? := code == $http2-refused-stream;
        abandon(stream);
      end;
    end;
  end;
  note-change(session, id);
end function;

define function receive-window-update
    (session :: <http2-session>, id :: <integer>, increment :: <integer>) => ()
  if (id == 0)
    if (increment == 0)
      connection-error($http2-protocol-error, "WINDOW_UPDATE of 0");
    end;
    with-lock (session.%lock)
      session.%send-window := session.%send-window + increment;
      if (session.%send-window > $maximum-window)
        connection-error($http2-flow-control-error, "the window is too large");
      end;
    end;
  else
    check-not-idle(session, id);
    with-lock (session.%lock)
      let stream = element(session.%streams, id, default: #f);
      if (stream)
        if (increment == 0)
          abandon-with-reset(stream, $http2-protocol-error);
        elseif (stream.%send-window + increment > $maximum-window)
          abandon-with-reset(stream, $http2-flow-control-error);
        else
          stream.%send-window := stream.%send-window + increment;
        end;
      end;
    end;
  end;
  if (id == 0)
    note-change(session, #t);
  else
    note-change(session, id);
  end;
end function;

define function receive-settings
    (session :: <http2-session>, flags :: <integer>, data :: <byte-vector>, bpos :: <integer>,
     epos :: <integer>)
 => ()
  if (flag-set?(flags, $ack-flag))
    if (bpos < epos)
      connection-error($http2-frame-size-error, "an acknowledgement of SETTINGS has settings");
    end;
  else
    if (modulo(epos - bpos, 6) ~== 0)
      connection-error($http2-frame-size-error, "SETTINGS has the wrong size");
    end;
    with-lock (session.%lock)
      for (pos :: <integer> from bpos below epos by 6)
        change-setting(session, get-integer(data, pos, 2), get-integer(data, pos + 2, 4));
      end;
      put-frame-header(session.%control, 0, $settings-frame, $ack-flag, 0);
    end;
    note-change(session, #t);
  end;
  session.%settings-received? := #t;
end function;

// The lock must be held.
define function change-setting
    (session :: <http2-session>, setting :: <integer>, value :: <integer>) => ()
  select (setting)
    $header-table-size-setting =>
      session.%smallest-table-size := min(value, session.%smallest-table-size | value);
      session.%latest-table-size := value;
    $enable-push-setting =>
      if (value > if (session.client-side?) 0 else 1 end)
        connection-error($http2-protocol-error, "invalid value for SETTINGS_ENABLE_PUSH");
      end;
    $maximum-streams-setting =>
      session.%peer-maximum-streams := value;
    $initial-window-setting =>
      if (value > $maximum-window)
        connection-error($http2-flow-control-error, "SETTINGS_INITIAL_WINDOW_SIZE is too large");
      end;
      // This applies to streams that have already started, and may make their windows negative.
      let change = value - session.%initial-send-window;
      session.%initial-send-window := value;
      for (stream :: <http2-stream> in session.%streams)
        stream.%send-window := stream.%send-window + change;
        if (stream.%send-window > $maximum-window)
          connection-error($http2-flow-control-error, "the window of a stream is too large");
        end;
      end;
    $maximum-frame-size-setting =>
      // Frames that are larger than the minimum are never sent.
      if (value < $maximum-payload | value > #xffffff)
        connection-error($http2-protocol-error, "invalid value for SETTINGS_MAX_FRAME_SIZE");
      end;
    otherwise =>
      #f;
  end select;
end function;
