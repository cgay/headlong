Module: http2-test-suite


// A session with no network. Input is made by the tests, and output goes in a buffer.
define class <test-session> (<object>)
  slot the-session :: <http2-session>;
  constant slot session-output :: <byte-buffer> = make(<byte-buffer>);
  constant slot session-streams :: <stretchy-vector> = make(<stretchy-vector>);
  constant slot session-fields :: <stretchy-vector> = make(<stretchy-vector>);
  constant slot session-encoder :: <hpack-encoder> = make(<hpack-encoder>);
end class;

define class <frame> (<object>)
  constant slot frame-type :: <integer>, required-init-keyword: type:;
  constant slot frame-flags :: <integer>, required-init-keyword: flags:;
  constant slot frame-id :: <integer>, required-init-keyword: id:;
  constant slot frame-payload :: <byte-vector>, required-init-keyword: payload:;
end class;

define constant $test-preface :: <byte-string> = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n";

// Make a session that has received the preface and empty settings, unless `start?` is false, and
// discard what it sent.
define function make-test-session
    (#rest options, #key start? = #t, #all-keys) => (test :: <test-session>)
  let test = make(<test-session>);
  test.the-session
    := make(<http2-session>,
            send: method (bytes, bpos, epos) put-bytes(test.session-output, bytes, bpos, epos) end,
            receive-request: method (stream, fields)
                               add!(test.session-streams, stream);
                               add!(test.session-fields, fields);
                             end,
            maximum-streams: element-of(options, maximum-streams:, 100),
            maximum-head-bytes: element-of(options, maximum-head-bytes:, 65536));
  start-session(test.the-session);
  if (start?)
    input-string(test, $test-preface);
    input-frame(test, 4, 0, 0, #[]);
    sent-frames(test);
  end;
  test
end function;

define function element-of (options :: <sequence>, key :: <symbol>, default) => (value)
  let index = find-key(options, curry(\==, key));
  if (index) options[index + 1] else default end
end function;

define function input-bytes
    (test :: <test-session>, buffer :: <byte-buffer>) => (next :: <integer>)
  let next = process-session-input(test.the-session, buffer.byte-buffer-bytes, 0,
                                   buffer.byte-buffer-count);
  flush-session(test.the-session);
  next
end function;

define function input-string (test :: <test-session>, string :: <byte-string>) => ()
  let buffer = make(<byte-buffer>);
  put-string(buffer, string);
  input-bytes(test, buffer);
end function;

define function input-frame
    (test :: <test-session>, type, flags, id, payload :: <sequence>) => ()
  let buffer = make(<byte-buffer>);
  put-frame-header(buffer, payload.size, type, flags, id);
  for (byte in payload)
    put-byte(buffer, if (instance?(byte, <character>)) as(<integer>, byte) else byte end);
  end;
  input-bytes(test, buffer);
end function;

// Return the bytes of a header block.
define function header-block (test :: <test-session>, #rest fields) => (bytes :: <byte-vector>)
  let buffer = make(<byte-buffer>);
  start-header-block(test.session-encoder, buffer);
  for (i from 0 below fields.size by 2)
    put-header-field(test.session-encoder, buffer, fields[i], fields[i + 1]);
  end;
  copy-sequence(buffer.byte-buffer-bytes, end: buffer.byte-buffer-count)
end function;

define constant $end-headers = 4;
define constant $end-stream = 1;

// Start a stream and return it.
define function input-request
    (test :: <test-session>, id :: <integer>, #key end? = #t) => (stream)
  let count = test.session-streams.size;
  input-frame(test, 1, logior($end-headers, if (end?) $end-stream else 0 end), id,
              header-block(test, ":method", "GET", ":path", "/"));
  test.session-streams.size > count & test.session-streams.last
end function;

// Return everything sent since the last call.
define function sent-frames (test :: <test-session>) => (frames :: <sequence>)
  let output = test.session-output;
  let bytes = output.byte-buffer-bytes;
  let frames = make(<stretchy-vector>);
  iterate loop (pos = 0)
    if (pos < output.byte-buffer-count)
      let start = pos + 9;
      let next = start + get-integer(bytes, pos, 3);
      add!(frames, make(<frame>, type: bytes[pos + 3], flags: bytes[pos + 4],
                        id: get-integer(bytes, pos + 5, 4),
                        payload: copy-sequence(bytes, start: start, end: next)));
      loop(next);
    end;
  end;
  output.byte-buffer-count := 0;
  frames
end function;

// Describe frames in a way that is easy to compare. Those with an integer include that.
define function describe-frames (frames :: <sequence>) => (strings :: <list>)
  map-as(<list>,
         method (frame)
           let type = frame.frame-type;
           let payload = frame.frame-payload;
           let name = #["DATA", "HEADERS", "PRIORITY", "RST_STREAM", "SETTINGS", "PUSH_PROMISE",
                        "PING", "GOAWAY", "WINDOW_UPDATE", "CONTINUATION"][type];
           let value = select (type)
                         3, 8 => get-integer(payload, 0, 4);
                         7 => get-integer(payload, 4, 4);
                         otherwise => payload.size;
                       end;
           format-to-string("%s %d/%d %d", name, frame.frame-id, frame.frame-flags, value)
         end,
         frames)
end function;

define function sent (test :: <test-session>) => (strings :: <list>)
  describe-frames(sent-frames(test))
end function;

// Return the code of the <http2-error> that `fn` signals, or #f.
define function error-code (fn :: <function>) => (code :: false-or(<integer>))
  block ()
    fn();
    #f
  exception (err :: <http2-error>)
    err.http2-error-code
  end
end function;

// The body of an exception clause can use the session, whatever signalled the error.
define test test-use-session-after-error ()
  let test = make-test-session();
  let session = test.the-session;
  let stream = input-request(test, 1, end?: #f);
  sent-frames(test);
  local method check-use (fn :: <function>, expected :: <sequence>)
          let result = block ()
                         fn();
                         #"no error"
                       exception (err :: <error>)
                         write-stream(stream, method (put) put(":status", "200") end,
                                      "", 0, 0, #f);
                         sent(test)
                       end;
          assert-equal(expected, result);
        end;
  check-use(curry(read-stream, stream, timeout: 0.01), #("HEADERS 1/4 1"));
  input-frame(test, 4, 0, 0, #[0, 4, 0, 0, 0, 2]);
  sent-frames(test);
  check-use(method () write-stream(stream, #f, "abcd", 0, 4, #f, timeout: 0.01) end,
            #("DATA 1/0 2", "HEADERS 1/4 1"));
end test;

// The same for errors that close the connection, while the lock was held.
define test test-close-session-after-error ()
  for (item in list(list(8, 0, #[#x7f, #xff, #xff, #xff]), list(4, 0, #[0, 2, 0, 0, 0, 2])))
    let test = make-test-session();
    block ()
      input-frame(test, item[0], 0, item[1], item[2]);
    exception (err :: <http2-error>)
      close-session(test.the-session, err.http2-error-code);
      flush-session(test.the-session);
    end;
    assert-equal("GOAWAY", copy-sequence(sent(test).last, end: 6));
  end;
end test;

define function bytes (n :: <integer>, #key fill = 0) => (bytes :: <byte-vector>)
  make(<byte-vector>, size: n, fill: fill)
end function;

define test test-session-start ()
  let test = make-test-session(start?: #f);
  assert-equal(#("SETTINGS 0/0 18", "WINDOW_UPDATE 0/0 458753"), sent(test));
  let buffer = make(<byte-buffer>);
  put-string(buffer, $test-preface);
  put-frame-header(buffer, 6, 4, 0, 0);
  put-uint(buffer, 1, 2);
  put-uint(buffer, 0, 4);
  // However it's divided, everything before the last incomplete part is used.
  let data = buffer.byte-buffer-bytes;
  let pos = 0;
  for (epos from 0 to buffer.byte-buffer-count)
    pos := process-session-input(test.the-session, data, pos, epos);
  end;
  assert-equal(buffer.byte-buffer-count, pos);
  flush-session(test.the-session);
  assert-equal(#("SETTINGS 0/1 0"), sent(test));
end test;

define test test-invalid-session-start ()
  assert-equal($http2-protocol-error,
               error-code(method ()
                            input-string(make-test-session(start?: #f), "GET / HTTP/1.1\r\n");
                          end));
  assert-equal($http2-protocol-error,
               error-code(method ()
                            let test = make-test-session(start?: #f);
                            input-string(test, $test-preface);
                            input-frame(test, 6, 0, 0, bytes(8));
                          end),
               "the first frame isn't SETTINGS");
end test;

// Each is the type, flags, stream and payload of a frame. Stream 1 is open, stream 3 has been
// closed by both sides, and none after that has been started.
define test test-connection-errors ()
  let window = as(<byte-vector>, #[#x7f, #xff, #xff, #xff]);
  for (item in list(list($http2-frame-size-error, 0, 0, 1, bytes(16385)),
                    list($http2-protocol-error, 0, 0, 0, bytes(1)),
                    list($http2-protocol-error, 0, 0, 5, bytes(1)),
                    list($http2-protocol-error, 0, 0, 2, bytes(1)),
                    list($http2-protocol-error, 0, 8, 1, #[1]),
                    list($http2-frame-size-error, 0, 8, 1, #[]),
                    list($http2-protocol-error, 1, 5, 0, #[#x82]),
                    list($http2-protocol-error, 1, 5, 6, #[#x82]),
                    list($http2-stream-closed, 1, 5, 3, #[#x82]),
                    list($http2-compression-error, 1, 5, 5, #[#x80]),
                    list($http2-protocol-error, 1, 13, 5, #[2, #x82]),
                    list($http2-frame-size-error, 1, 37, 5, #[0, 0, 0, 0]),
                    list($http2-protocol-error, 2, 0, 0, bytes(5)),
                    list($http2-protocol-error, 3, 0, 0, bytes(4)),
                    list($http2-protocol-error, 3, 0, 5, bytes(4)),
                    list($http2-frame-size-error, 3, 0, 1, bytes(3)),
                    list($http2-protocol-error, 4, 0, 1, #[]),
                    list($http2-frame-size-error, 4, 0, 0, bytes(5)),
                    list($http2-frame-size-error, 4, 1, 0, bytes(6)),
                    list($http2-protocol-error, 4, 0, 0, #[0, 2, 0, 0, 0, 2]),
                    list($http2-flow-control-error, 4, 0, 0, #[0, 4, #x80, 0, 0, 0]),
                    list($http2-protocol-error, 4, 0, 0, #[0, 5, 0, 0, #x3f, #xff]),
                    list($http2-protocol-error, 4, 0, 0, #[0, 5, 1, 0, 0, 0]),
                    list($http2-protocol-error, 5, 4, 1, bytes(4)),
                    list($http2-protocol-error, 6, 0, 1, bytes(8)),
                    list($http2-frame-size-error, 6, 0, 0, bytes(7)),
                    list($http2-protocol-error, 7, 0, 1, bytes(8)),
                    list($http2-frame-size-error, 7, 0, 0, bytes(7)),
                    list($http2-frame-size-error, 8, 0, 0, bytes(3)),
                    list($http2-protocol-error, 8, 0, 0, bytes(4)),
                    list($http2-flow-control-error, 8, 0, 0, window),
                    list($http2-protocol-error, 8, 0, 5, #[0, 0, 0, 1]),
                    list($http2-protocol-error, 9, 4, 1, #[#x82])))
    let test = make-test-session();
    input-request(test, 1, end?: #f);
    write-stream(input-request(test, 3), method (put) put(":status", "200") end, "", 0, 0, #t);
    assert-equal(item[0],
                 error-code(curry(input-frame, test, item[1], item[2], item[3], item[4])),
                 "type %d, flags %d, stream %d, %d bytes",
                 item[1], item[2], item[3], item[4].size);
  end;
end test;

define test test-stream-errors ()
  for (item in list(list("RST_STREAM 1/0 1", 8, 0, 1, bytes(4)),
                    list("RST_STREAM 1/0 3", 8, 0, 1, #[#x7f, #xff, #xff, #xff]),
                    list("RST_STREAM 1/0 6", 2, 0, 1, bytes(4)),
                    list("RST_STREAM 1/0 1", 2, 0, 1, #[0, 0, 0, 1, 0]),
                    list("RST_STREAM 1/0 1", 1, 4, 1, #[#x82]),       // Trailers without an end
                    list("RST_STREAM 1/0 1", 1, 5, 1, #[#x82]),       // ":method" in trailers
                    list("RST_STREAM 3/0 5", 0, 0, 3, bytes(1)),      // Closed by the client
                    list("RST_STREAM 3/0 5", 1, 5, 3, #[#x82]),
                    list("RST_STREAM 5/0 5", 0, 0, 5, bytes(1)),      // Closed by both
                    list("RST_STREAM 5/0 6", 2, 0, 5, bytes(4)),
                    list("RST_STREAM 7/0 1", 1, 37, 7, #[0, 0, 0, 7, 0, #x82])))
    let test = make-test-session();
    input-request(test, 1, end?: #f);
    input-request(test, 3);
    write-stream(input-request(test, 5), method (put) put(":status", "200") end, "", 0, 0, #t);
    sent-frames(test);
    input-frame(test, item[1], item[2], item[3], item[4]);
    assert-equal(list(item[0]), sent(test));
  end;
end test;

define test test-ignored-frames ()
  let test = make-test-session();
  input-request(test, 1);
  input-frame(test, 99, 255, 1, bytes(10));
  input-frame(test, 99, 255, 0, #[]);
  input-frame(test, 2, 0, 9, bytes(5));
  input-frame(test, 4, 1, 0, #[]);
  input-frame(test, 4, 0, 0, #[0, 77, 1, 2, 3, 4]);
  input-frame(test, 6, 0, 0, #[1, 2, 3, 4, 5, 6, 7, 8]);
  input-frame(test, 6, 1, 0, bytes(8));
  assert-equal(#("SETTINGS 0/1 0", "PING 0/1 8"), sent(test));
end test;

define test test-header-blocks ()
  let test = make-test-session();
  let data = header-block(test, ":method", "GET", "a", "b");
  input-frame(test, 1, 9, 1, concatenate(#[3], copy-sequence(data, end: 1), bytes(3)));
  input-frame(test, 9, 0, 1, #[]);
  assert-equal(0, test.session-streams.size);
  input-frame(test, 9, 4, 1, copy-sequence(data, start: 1));
  assert-equal(#[":method", "GET", "a", "b"], as(<vector>, test.session-fields[0]));
  assert-true(test.session-streams[0].http2-stream-ended?);
  // Nothing else may be sent in the middle of one.
  for (item in list(list(0, 0, 1), list(6, 0, 0), list(9, 4, 5), list(1, 4, 3), list(99, 0, 0)))
    let test = make-test-session();
    input-frame(test, 1, 0, 3, #[#x82]);
    assert-equal($http2-protocol-error,
                 error-code(curry(input-frame, test, item[0], item[1], item[2], bytes(8))));
  end;
end test;

define test test-header-limits ()
  let test = make-test-session(maximum-head-bytes: 1000);
  input-frame(test, 1, 5, 1, header-block(test, "a", make(<byte-string>, size: 1100, fill: '0')));
  assert-equal(#f, test.session-fields[0], "too large after decompression");
  assert-equal($http2-enhance-your-calm,
               error-code(curry(input-frame, test, 1, 5, 3, bytes(1001))));
  let test = make-test-session();
  input-frame(test, 1, 0, 1, #[]);
  assert-equal($http2-enhance-your-calm,
               error-code(method ()
                            for (i from 0 below 1000) input-frame(test, 9, 0, 1, #[]) end;
                          end),
               "too many empty frames");
end test;

define test test-maximum-streams ()
  let test = make-test-session(maximum-streams: 2);
  let stream1 = input-request(test, 1);
  let stream3 = input-request(test, 3);
  assert-false(input-request(test, 5));
  assert-equal(#("RST_STREAM 5/0 7"), sent(test));
  reset-stream(stream1, $http2-cancel);
  assert-true(input-request(test, 7));
  // Streams that the client resets still count until they're released.
  input-frame(test, 3, 0, 7, bytes(4));
  assert-true(input-request(test, 9));
  input-frame(test, 3, 0, 9, bytes(4));
  assert-false(input-request(test, 11));
  assert-equal(3, release-stream(stream3, $http2-cancel));
  assert-true(input-request(test, 13));
end test;

define test test-too-many-replies ()
  let test = make-test-session();
  let buffer = make(<byte-buffer>);
  for (i from 0 to floor/($maximum-control-bytes, 17))
    put-frame-header(buffer, 8, 6, 0, 0);
    put-bytes(buffer, bytes(8), 0, 8);
  end;
  assert-equal($http2-enhance-your-calm, error-code(curry(input-bytes, test, buffer)));
end test;

define test test-read-stream ()
  let test = make-test-session();
  let stream = input-request(test, 1, end?: #f);
  local method next ()
          let (data, bpos, epos) = read-stream(stream, timeout: 0.05);
          as(<string>, map-as(<vector>, curry(as, <character>),
                              copy-sequence(data, start: bpos, end: epos)))
        end;
  input-frame(test, 0, 0, 1, "abc");
  let (_, bpos, epos, last?) = read-stream(stream);
  assert-equal(3, epos - bpos);
  assert-false(last?, "a body that hasn't ended may have more");
  input-frame(test, 0, 0, 1, "abc");
  input-frame(test, 0, 8, 1, concatenate(#[2], "def", #[0, 0]));
  assert-equal("abcdef", next());
  assert-signals(<socket-timeout-error>, next(), "no more data in time is an error");
  input-frame(test, 0, 1, 1, "gh");
  assert-equal("gh", next());
  assert-equal("", next());
  assert-equal("", next());
  // Trailers can end a body too.
  let stream3 = input-request(test, 3, end?: #f);
  input-frame(test, 1, 5, 3, header-block(test, "a", "b"));
  stream := stream3;
  assert-equal("", next());
  // Data that arrived before a reset is discarded.
  stream := input-request(test, 5, end?: #f);
  input-frame(test, 0, 0, 5, "abc");
  input-frame(test, 3, 0, 5, bytes(4));
  assert-signals(<http2-stream-error>, next(), "reading from a stream that was reset is an error");
  stream := input-request(test, 7, end?: #f);
  end-session-input(test.the-session);
  assert-signals(<http2-stream-error>, next(), "waiting after the end of input is an error");
end test;

define test test-body-length ()
  for (item in #(#(3, #("ab", "c"), #t), #(3, #("ab"), #f), #(3, #("ab", "cd"), #f),
                 #(0, #(""), #t)))
    let (count, parts, ok?) = apply(values, item);
    let test = make-test-session();
    let stream = input-request(test, 1, end?: #f);
    assert-true(expect-stream-bytes(stream, count));
    for (part in parts, i from 1)
      input-frame(test, 0, if (i == parts.size) 1 else 0 end, 1, part);
    end;
    assert-equal(if (ok?) #() else #("RST_STREAM 1/0 1") end, sent(test));
  end;
  let test = make-test-session();
  assert-false(expect-stream-bytes(input-request(test, 1), 5));
end test;

// The client may send more only after what it sent has been read.
define test test-receive-windows ()
  let test = make-test-session();
  let stream = input-request(test, 1, end?: #f);
  let part = bytes(16384);
  for (i from 0 below 8)
    input-frame(test, 0, 0, 1, part);
  end;
  assert-equal(#(), sent(test));
  read-stream(stream);
  assert-equal(#("WINDOW_UPDATE 1/0 131072"), sent(test));
  for (i from 0 below 8)
    input-frame(test, 0, 0, 1, part);
  end;
  input-frame(test, 0, 0, 1, bytes(1));
  assert-equal(#("WINDOW_UPDATE 0/0 262144", "RST_STREAM 1/0 3"), sort-sent(sent(test)));
  // Data for a stream that was reset recently is ignored, but it still counts.
  for (i from 0 below 16)
    input-frame(test, 0, 0, 1, part);
  end;
  assert-equal(#("WINDOW_UPDATE 0/0 262145"), sent(test));
  // The window for the connection.
  let test = make-test-session();
  for (id from 1 below 9 by 2)
    input-request(test, id, end?: #f);
    for (i from 0 below 8)
      input-frame(test, 0, 0, id, part);
    end;
  end;
  input-request(test, 9, end?: #f);
  assert-equal($http2-flow-control-error,
               error-code(curry(input-frame, test, 0, 0, 9, bytes(1))));
end test;

define function sort-sent (strings :: <list>) => (strings :: <list>)
  as(<list>, sort(strings, test: \>))
end function;

define test test-write-stream ()
  let test = make-test-session();
  local method put-status (put) put(":status", "200") end;
  let stream = input-request(test, 1);
  write-stream(stream, put-status, "", 0, 0, #f);
  write-stream(stream, #f, bytes(40000), 0, 40000, #f);
  write-stream(stream, #f, "", 0, 0, #t);
  assert-equal(#("HEADERS 1/4 1", "DATA 1/0 16384", "DATA 1/0 16384", "DATA 1/0 7232",
                 "DATA 1/1 0"),
               sent(test));
  write-stream(input-request(test, 3), put-status, "abc", 1, 3, #t);
  write-stream(input-request(test, 5), put-status, "", 0, 0, #t);
  assert-equal(#("HEADERS 3/4 1", "DATA 3/1 2", "HEADERS 5/5 1"), sent(test));
  // Header blocks may be larger than a frame.
  write-stream(input-request(test, 7),
               method (put)
                 // This isn't any smaller after compression.
                 put("a", make(<byte-string>, size: 20000, fill: '\\'));
               end,
               "", 0, 0, #t);
  let frames = sent(test);
  assert-equal(#("HEADERS 7/1 16384"), copy-sequence(frames, end: 1));
  assert-equal(2, frames.size);
end test;

// A body that isn't read doesn't use up the window for the connection.
define test test-unread-bodies ()
  let test = make-test-session();
  for (id from 1 below 20 by 2)
    let stream = input-request(test, id, end?: #f);
    for (i from 0 below 4)
      input-frame(test, 0, if (i == 3) $end-stream else 0 end, id, bytes(16384));
    end;
    write-stream(stream, method (put) put(":status", "200") end, "", 0, 0, #t);
    release-stream(stream, $http2-no-error);
  end;
  flush-session(test.the-session);
  assert-equal(#("WINDOW_UPDATE 0/0 262144", "WINDOW_UPDATE 0/0 262144"),
               choose(method (string) string[0] == 'W' end, sent(test)));
end test;

define test test-send-windows ()
  let test = make-test-session();
  local method window-update (id, n)
          input-frame(test, 8, 0, id, vector(0, 0, ash(n, -8), logand(n, #xff)));
        end;
  // This applies to streams that have started already.
  let stream = input-request(test, 1);
  input-frame(test, 4, 0, 0, #[0, 4, 0, 0, 0, 10]);
  sent-frames(test);
  assert-signals(<socket-timeout-error>,
                 write-stream(stream, method (put) put(":status", "200") end, bytes(15), 0, 15, #t,
                              timeout: 0.05),
                 "waiting too long for the window is an error");
  assert-equal(#("HEADERS 1/4 1", "DATA 1/0 10"), sent(test));
  // Another thread continues when there's space.
  let writer = make(<thread>, function: method ()
                                          write-stream(stream, #f, bytes(8), 0, 8, #t, timeout: 5);
                                        end);
  sleep(0.05);
  window-update(1, 3);
  sleep(0.05);
  // Now the window is -5, and then 5.
  input-frame(test, 4, 0, 0, #[0, 4, 0, 0, 0, 5]);
  window-update(1, 10);
  join-thread(writer);
  assert-equal(#("DATA 1/0 3", "DATA 1/1 5"),
               choose(method (string) string[0] == 'D' end, sent(test)));
  // The window for the connection is 65535 - 18, and other streams can use the rest.
  input-frame(test, 4, 0, 0, #[0, 4, 0, 1, 0, 0]);
  let stream = input-request(test, 3);
  sent-frames(test);
  assert-signals(<socket-timeout-error>,
                 write-stream(stream, #f, bytes(65536), 0, 65536, #t, timeout: 0.05),
                 "waiting too long for the connection's window is an error");
  assert-equal(65535 - 18,
               reduce(method (sum, frame) sum + frame.frame-payload.size end, 0,
                      sent-frames(test)));
  // A reset ends the wait.
  let class = #f;
  let writer = make(<thread>, function: method ()
                                          class := block ()
                                                     write-stream(stream, #f, "a", 0, 1, #t);
                                                   exception (err :: <error>)
                                                     err.object-class
                                                   end;
                                        end);
  sleep(0.05);
  input-frame(test, 3, 0, 3, bytes(4));
  join-thread(writer);
  assert-equal(<http2-stream-error>, class);
end test;

define test test-table-size-setting ()
  let test = make-test-session();
  input-frame(test, 4, 0, 0, #[0, 1, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0]);
  sent-frames(test);
  write-stream(input-request(test, 1), method (put) put(":status", "200") end, "", 0, 0, #t);
  // The smallest and then the latest, which isn't more than the default.
  assert-equal(#[#x20, #x3f, #xe1, #x1f, #x88],
               as(<simple-object-vector>, sent-frames(test)[0].frame-payload));
end test;

define test test-close-session ()
  let test = make-test-session();
  let stream = input-request(test, 1);
  close-session(test.the-session, $http2-no-error);
  close-session(test.the-session, $http2-internal-error);
  assert-true(test.the-session.http2-session-closing?);
  assert-false(input-request(test, 3));
  assert-equal(#("GOAWAY 0/0 0", "RST_STREAM 3/0 7"), sent(test));
  // What was started before can finish.
  write-stream(stream, method (put) put(":status", "200") end, "", 0, 0, #t);
  assert-equal(#("HEADERS 1/5 1"), sent(test));
end test;

define test test-failed-session ()
  let test = make-test-session();
  let session = test.the-session;
  let stream = input-request(test, 1);
  fail-session(session);
  assert-signals(<http2-stream-error>, write-stream(stream, #f, "a", 0, 1, #t),
                 "sending after the connection failed is an error");
  // An error in the function that sends.
  let session = make(<http2-session>, receive-request: always(#f),
                     send: method (bytes, bpos, epos) error("expected") end);
  assert-signals(<error>, start-session(session), "an error while sending is signalled");
  assert-false(session-output-waiting?(session));
end test;

// Whatever arrives, the only error is <http2-error>.
define test test-random-frames ()
  let source = make(<random>, seed: 1);
  let codes = make(<stretchy-vector>);
  for (i from 0 below 3000)
    let test = make-test-session();
    let stream = input-request(test, 1, end?: #f);
    input-request(test, 3);
    let code = error-code(method ()
                            for (j from 0 below 20)
                              let payload = bytes(random-below(source, 12));
                              for (k from 0 below payload.size)
                                payload[k] := random-below(source, 256);
                              end;
                              input-frame(test, random-below(source, 11),
                                          random-below(source, 64),
                                          random-below(source, 8), payload);
                            end;
                          end);
    if (code)
      add-new!(codes, code);
    end;
  end;
  // At least these should happen.
  for (code in list($http2-protocol-error, $http2-frame-size-error, $http2-compression-error))
    assert-true(member?(code, codes), "code %d", code);
  end;
end test;

define function random-below (source, n :: <integer>) => (n :: <integer>)
  random(n, random: source)
end function;


// --------------------------------------------------------------------------------
// The client's side

// Make a client's session that has received the server's settings, and discard what it sent.
define function make-client-session () => (test :: <test-session>)
  let test = make(<test-session>);
  test.the-session
    := make(<http2-session>,
            send: method (bytes, bpos, epos)
                    put-bytes(test.session-output, bytes, bpos, epos)
                  end);
  start-session(test.the-session);
  test.session-output.byte-buffer-count := 0;
  input-frame(test, 4, 0, 0, #[]);
  sent-frames(test);
  test
end function;

define function put-get (put :: <function>) => ()
  put(":method", "GET");
end function;

// Open a stream and send a request.
define function send-get (test :: <test-session>, #key end? = #t) => (stream :: <http2-stream>)
  let stream = open-stream(test.the-session);
  write-stream(stream, put-get, "", 0, 0, end?);
  stream
end function;

define function input-response
    (test :: <test-session>, id :: <integer>, flags :: <integer>, #rest fields) => ()
  input-frame(test, 1, flags, id, apply(header-block, test, fields));
end function;

define test test-client-session-start ()
  let test = make(<test-session>);
  let session = make(<http2-session>,
                     send: method (bytes, bpos, epos)
                             put-bytes(test.session-output, bytes, bpos, epos)
                           end);
  start-session(session);
  let bytes = test.session-output.byte-buffer-bytes;
  assert-equal($test-preface,
               map-as(<string>, curry(as, <character>),
                      copy-sequence(bytes, end: $test-preface.size)));
  // SETTINGS_ENABLE_PUSH is 0.
  assert-equal(#[0, 0, 18, 4, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0],
               as(<simple-object-vector>,
                  copy-sequence(bytes, start: $test-preface.size, end: $test-preface.size + 15)));
end test;

define test test-client-response ()
  let test = make-client-session();
  // Numbers are given in the order that requests are sent.
  let stream3 = open-stream(test.the-session);
  let stream1 = send-get(test);
  write-stream(stream3, put-get, "", 0, 0, #t);
  assert-equal(#(1, 3), map-as(<list>, frame-id, sent-frames(test)));
  assert-signals(<socket-timeout-error>, read-stream-fields(stream1, timeout: 0.01),
                 "no response in time is an error");
  input-response(test, 1, 4, ":status", "103", "a", "b");
  assert-false(http2-stream-fields-received?(stream1));
  input-response(test, 1, 4, ":status", "200", "c", "d");
  assert-true(http2-stream-fields-received?(stream1));
  assert-equal(#[":status", "200", "c", "d"], as(<vector>, read-stream-fields(stream1)));
  assert-false(stream-bytes-available?(stream1));
  input-frame(test, 0, 0, 1, "abc");
  assert-true(stream-bytes-available?(stream1));
  input-response(test, 1, 5, "e", "f");
  let (_, bpos, epos, last?) = read-stream(stream1);
  assert-equal(3, epos - bpos);
  assert-true(last?);
  let (_, bpos, epos, last?) = read-stream(stream1);
  assert-equal(bpos, epos);
  assert-true(last?);
  assert-equal(#["e", "f"], as(<vector>, http2-stream-trailers(stream1)));
  input-response(test, 3, 5, ":status", "204");
  assert-true(stream3.http2-stream-ended?);
  assert-equal(1, release-stream(stream1, $http2-cancel));
  assert-equal(0, release-stream(stream3, $http2-cancel));
  assert-equal(#(), sent(test));
end test;

define test test-client-connection-errors ()
  for (item in list(list(1, 5, 2), list(1, 5, 3), list(0, 0, 3), list(3, 0, 3), list(5, 4, 1)))
    let test = make-client-session();
    send-get(test);
    assert-equal($http2-protocol-error,
                 error-code(curry(input-frame, test, item[0], item[1], item[2], bytes(4))),
                 "type %d for stream %d", item[0], item[2]);
  end;
  let test = make-client-session();
  assert-equal($http2-protocol-error,
               error-code(curry(input-frame, test, 4, 0, 0, #[0, 2, 0, 0, 0, 1])),
               "a server can't allow push");
end test;

define test test-client-stream-errors ()
  // Data before the head.
  let test = make-client-session();
  let stream = send-get(test);
  sent-frames(test);
  input-frame(test, 0, 0, 1, "a");
  assert-equal(#("RST_STREAM 1/0 1"), sent(test));
  assert-signals(<http2-stream-error>, read-stream-fields(stream),
                 "an invalid response is an error");
  // What was already on its way after a reset is ignored.
  input-response(test, 1, 4, ":status", "200");
  input-frame(test, 0, 0, 1, "a");
  assert-equal(#(), sent(test));
  // An interim response can't be the last.
  send-get(test);
  sent-frames(test);
  input-response(test, 3, 5, ":status", "100");
  assert-equal(#("RST_STREAM 3/0 1"), sent(test));
  // Nothing is sent for a stream that hasn't been started.
  reset-stream(open-stream(test.the-session), $http2-cancel);
  flush-session(test.the-session);
  assert-equal(#(), sent(test));
end test;

define function refused? (fn :: <function>) => (refused? :: <boolean>)
  block ()
    fn();
    #f
  exception (err :: <http2-stream-error>)
    err.http2-stream-refused?
  end
end function;

define test test-client-refused-streams ()
  let test = make-client-session();
  let streams = map(method (i) send-get(test) end, range(from: 0, below: 3));
  let unsent = open-stream(test.the-session);
  input-frame(test, 3, 0, 1, #[0, 0, 0, 7]);
  assert-true(refused?(curry(read-stream-fields, streams[0])));
  // GOAWAY, in which the last stream is 3.
  input-frame(test, 7, 0, 0, #[0, 0, 0, 3, 0, 0, 0, 0]);
  assert-true(refused?(curry(read-stream-fields, streams[2])));
  assert-true(refused?(curry(write-stream, unsent, put-get, "", 0, 0, #t)));
  assert-true(test.the-session.http2-session-closing?);
  assert-false(open-stream(test.the-session));
  input-response(test, 3, 5, ":status", "200");
  assert-true(read-stream-fields(streams[1]));
  // Any other reset isn't a refusal.
  let test = make-client-session();
  let stream = send-get(test);
  input-frame(test, 3, 0, 1, #[0, 0, 0, 8]);
  assert-false(refused?(curry(read-stream-fields, stream)));
end test;

define test test-client-maximum-streams ()
  let test = make-client-session();
  input-frame(test, 4, 0, 0, #[0, 3, 0, 0, 0, 2]);
  let stream = open-stream(test.the-session);
  assert-true(open-stream(test.the-session));
  assert-false(open-stream(test.the-session));
  assert-false(test.the-session.http2-session-closing?);
  release-stream(stream, $http2-cancel);
  assert-true(open-stream(test.the-session));
end test;

// The reader may wake a stream while another thread releases it.
define test test-release-while-waking ()
  let test = make-client-session();
  let session = test.the-session;
  let done? = #f;
  let problem = #f;
  let waker = make(<thread>,
                   function: method ()
                               block ()
                                 while (~done?)
                                   wake-streams(session);
                                   wake-stream(session, 0);
                                 end;
                               exception (err :: <error>)
                                 problem := err;
                               end;
                             end);
  for (i from 1 to 300)
    // This isn't sent, so there's no limit on how many there are.
    let stream = open-stream(session);
    block ()
      read-stream-fields(stream, timeout: 0.0001);
    exception (<socket-timeout-error>)
      #f
    end;
    release-stream(stream, $http2-cancel);
  end;
  done? := #t;
  join-thread(waker);
  assert-false(problem, "waking a stream that is being released isn't an error");
end test;

// The server can respond without reading the whole request.
define test test-client-early-response ()
  let test = make-client-session();
  let stream = send-get(test, end?: #f);
  input-response(test, 1, 4, ":status", "200");
  input-frame(test, 0, 1, 1, "abc");
  input-frame(test, 3, 0, 1, bytes(4));
  assert-signals(<http2-stream-error>, write-stream(stream, #f, "a", 0, 1, #t),
                 "sending what the server doesn't want is an error");
  // The connection can end too.
  fail-session(test.the-session);
  assert-true(read-stream-fields(stream));
  let (_, bpos, epos) = read-stream(stream);
  assert-equal(3, epos - bpos);
  let (_, bpos, epos) = read-stream(stream);
  assert-equal(bpos, epos);
end test;

// The window for a response doesn't become full while the request is being sent.
define test test-client-receive-window ()
  let test = make-client-session();
  let stream = send-get(test, end?: #f);
  sent-frames(test);
  input-response(test, 1, 4, ":status", "200");
  for (i from 0 below 8)
    input-frame(test, 0, 0, 1, bytes(16384));
  end;
  assert-equal(#("WINDOW_UPDATE 1/0 65536", "WINDOW_UPDATE 1/0 65536"), sent(test));
  write-stream(stream, #f, "", 0, 0, #t);
  input-frame(test, 0, 0, 1, bytes(16384));
  assert-equal(#("DATA 1/1 0"), sent(test));
  // Only the last part hasn't been counted.
  read-stream(stream);
  for (i from 0 below 3)
    input-frame(test, 0, 0, 1, bytes(16384));
  end;
  assert-equal(#(), sent(test));
  read-stream(stream);
  assert-equal(#("WINDOW_UPDATE 1/0 65536"), sent(test));
end test;

// Large bodies are kept in several parts.
define test test-body-parts ()
  let test = make-client-session();
  let stream = send-get(test, end?: #f);
  input-response(test, 1, 4, ":status", "200");
  // Until the request has been sent, more may arrive than fits in the window.
  for (i from 0 below 100)
    input-frame(test, 0, if (i == 99) $end-stream else 0 end, 1, bytes(10000, fill: i));
  end;
  let (count, wrong-count, part-count)
    = iterate loop (count = 0, wrong-count = 0, part-count = 0)
        let (data, bpos, epos, last?) = read-stream(stream);
        for (i :: <integer> from bpos below epos)
          if (data[i] ~== floor/(count + i - bpos, 10000))
            wrong-count := wrong-count + 1;
          end;
        end;
        let count = count + epos - bpos;
        assert-equal(count == 1000000, last?);
        if (last?)
          values(count, wrong-count, part-count + 1)
        else
          loop(count, wrong-count, part-count + 1)
        end
      end;
  assert-equal(1000000, count);
  assert-equal(0, wrong-count);
  assert-true(part-count > 4, "there were %d parts", part-count);
end test;

// Send as much as the window allows, several times, and return how much that was each time. If
// `fast?` is true, the application looks for more before it has arrived, so it seems to be faster
// than the network.
define function window-sizes
    (test :: <test-session>, stream :: <http2-stream>, rounds :: <integer>, fast? :: <boolean>)
 => (sizes :: <sequence>)
  let window = 131072;
  let sizes = make(<stretchy-vector>);
  for (round from 0 below rounds)
    add!(sizes, window);
    iterate loop (first? = #t)
      if (window > 0)
        let nbytes = min(window, 16384);
        input-frame(test, 0, 0, 1, bytes(nbytes));
        window := window - nbytes;
        if (first? & fast?)
          read-stream(stream);
          assert-signals(<socket-timeout-error>, read-stream(stream, timeout: 0.001),
                         "no more data in time is an error");
        end;
        loop(#f);
      end;
    end;
    while (stream-bytes-available?(stream))
      read-stream(stream);
    end;
    for (frame in sent-frames(test))
      assert-equal(8, frame.frame-type);
      if (frame.frame-id == 1)
        window := window + get-integer(frame.frame-payload, 0, 4);
      end;
    end;
  end;
  // One more byte than the window is an error.
  while (window >= 0)
    let nbytes = min(window + 1, 16384);
    input-frame(test, 0, 0, 1, bytes(nbytes));
    window := window - nbytes;
  end;
  assert-true(member?("RST_STREAM 1/0 3", sent(test), test: \=));
  sizes
end function;

// The windows become larger only if the application waits for data.
define test test-growing-windows ()
  local
    method client-sizes (rounds, fast?)
      let test = make-client-session();
      let stream = send-get(test);
      sent-frames(test);
      input-response(test, 1, 4, ":status", "200");
      window-sizes(test, stream, rounds, fast?)
    end,
    method server-sizes (rounds, fast?)
      let test = make-test-session();
      window-sizes(test, input-request(test, 1, end?: #f), rounds, fast?)
    end,
    // What has been read is given back only when there's enough of it, so a window may be smaller.
    method check-largest (sizes, largest)
      let size = reduce1(max, sizes);
      assert-true(size > floor/(largest, 2) & size <= largest, "the largest of %= is about %d",
                  sizes, largest);
    end;
  check-largest(client-sizes(12, #t), 4 * 1024 * 1024);
  check-largest(server-sizes(12, #t), 1024 * 1024);
  check-largest(client-sizes(6, #f), 131072);
  check-largest(server-sizes(6, #f), 131072);
end test;

// A stream that was made before the setting arrived has the same window as others.
define test test-client-send-window ()
  let test = make-client-session();
  let stream = open-stream(test.the-session);
  input-frame(test, 4, 0, 0, #[0, 4, 0, 0, 0, 5]);
  sent-frames(test);
  write-stream(stream, put-get, "", 0, 0, #f);
  assert-signals(<socket-timeout-error>,
                 write-stream(stream, #f, bytes(9), 0, 9, #t, timeout: 0.01),
                 "waiting too long for the window is an error");
  assert-equal(#("HEADERS 1/4 1", "DATA 1/0 5"), sent(test));
end test;
