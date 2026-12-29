Module: http-server-internals
Synopsis: Waiting for input on many connections at once


define C-function poller-create
  parameter fds :: <C-int*>;
  result status :: <C-int>;
  c-name: "headlong_poller_create";
end C-function;

define C-function poller-close
  parameter fds :: <C-int*>;
  c-name: "headlong_poller_close";
end C-function;

define C-function poller-wake
  parameter fds :: <C-int*>;
  c-name: "headlong_poller_wake";
end C-function;

define C-function poller-add
  parameter poller :: <C-int>;
  parameter fd :: <C-int>;
  result status :: <C-int>;
  c-name: "headlong_poller_add";
end C-function;

define C-function poller-wait
  parameter fds :: <C-int*>;
  parameter ready :: <C-int*>;
  parameter count :: <C-int>;
  parameter timeout :: <C-int>;
  result ready-count :: <C-int>;
  c-name: "headlong_poller_wait";
end C-function;

// The address of the contents of a Dylan vector, as with-object-byte-storage provides it.
define simple-C-mapped-subtype <storage-address> (<C-void*>)
  export-map <machine-word>,
    export-function: identity;
end;

define C-function c-try-receive
  parameter fd :: <C-int>;
  parameter data :: <storage-address>;
  parameter start :: <C-int>;
  parameter count :: <C-int>;
  result nbytes :: <C-int>;
  c-name: "headlong_try_receive";
end C-function;

define C-function c-try-send
  parameter fd :: <C-int>;
  parameter data :: <storage-address>;
  parameter start :: <C-int>;
  parameter count :: <C-int>;
  result nbytes :: <C-int>;
  c-name: "headlong_try_send";
end C-function;


// --------------------------------------------------------------------------------
// The poller

// Connections that are waiting for the client don't need a worker. The poller has one thread, that
// waits for all of them, and calls %ready with each that has input or whose time is up.
define sealed class <poller> (<object>)
  constant slot %ready :: <function>, required-init-keyword: ready:;
  constant slot %report :: <function>, required-init-keyword: report:;
  slot %thread :: false-or(<thread>) = #f;
  // For the functions above.
  constant slot %fds :: <C-int*> = make(<C-int*>, element-count: 3);
  constant slot %ready-fds :: <C-int*> = make(<C-int*>, element-count: $maximum-ready);

  // The lock is for the slots below.
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  // Maps descriptors to the connections that are waiting.
  constant slot %waiting :: <table> = make(<table>);
  // When the thread will next look for connections whose time is up, in milliseconds, or #f if
  // it's waiting forever.
  slot %next-check :: false-or(<integer>) = #f;
  slot %running? :: <boolean> = #f;
  // Whether to call %ready with the connections that are idle, whatever their deadlines are.
  slot %return-idle? :: <boolean> = #f;
end class;

define constant $maximum-ready :: <integer> = 256;

// The least time between looking at every connection to find those whose time is up.
define constant $check-interval :: <integer> = 20;

define function start-poller (poller :: <poller>) => ()
  if (poller-create(poller.%fds) ~== 0)
    server-error("can't make a poller for connections");
  end;
  poller.%running? := #t;
  poller.%thread := make(<thread>, name: "HTTP poller", function: curry(run-poller, poller));
end function;

// There must be no connections left.
define function stop-poller (poller :: <poller>) => ()
  if (poller.%thread)
    with-lock (poller.%lock)
      poller.%running? := #f;
      poller-wake(poller.%fds);
    end;
    join-thread(poller.%thread);
    poller.%thread := #f;       // As in stop-server, so that the thread can be finalized.
  end;
end function;

// Call %ready with a connection when it has input, or when its deadline passes. After this returns
// true, another thread may already be using the connection. Returns #f if it can't be done.
define function add-to-poller
    (poller :: <poller>, conn :: <connection>) => (added? :: <boolean>)
  let fd = conn.%socket.socket-descriptor;
  let deadline = conn.%deadline;
  // The lock is held during poller-add so that the descriptors aren't closed meanwhile.
  with-lock (poller.%lock)
    if (poller.%running?)
      poller.%waiting[fd] := conn;
      if (poller-add(poller.%fds[0], fd) == 0)
        if (deadline & (~poller.%next-check | deadline < poller.%next-check))
          poller.%next-check := deadline;
          poller-wake(poller.%fds);
        end;
        #t
      else
        remove-key!(poller.%waiting, fd);
        #f
      end
    end
  end
end function;

// Call %ready soon with the connections that are waiting for another request.
define function return-idle-connections (poller :: <poller>) => ()
  with-lock (poller.%lock)
    if (poller.%running?)
      poller.%return-idle? := #t;
      poller-wake(poller.%fds);
    end;
  end;
end function;

define function run-poller (poller :: <poller>) => ()
  let failed? = #f;
  iterate loop ()
    let (running?, timeout, expired) = prepare-to-wait(poller);
    do(poller.%ready, expired);
    if (running?)
      let count = poller-wait(poller.%fds, poller.%ready-fds, $maximum-ready,
                              if (empty?(expired)) timeout else 0 end);
      if (count < 0)
        // This shouldn't happen. If it does, avoid a busy loop.
        if (~failed?)
          poller.%report("error waiting for connections");
        end;
        failed? := #t;
        sleep(0.1);
      end;
      for (i :: <integer> from 0 below count)
        let conn = remove-waiting(poller, poller.%ready-fds[i]);
        if (conn)
          poller.%ready(conn);
        end;
      end;
      loop();
    end;
  end;
  poller-close(poller.%fds);
end function;

// If the descriptor was closed and is now used by another connection, that is returned although it
// may have no input. The worker finds that out.
define function remove-waiting
    (poller :: <poller>, fd :: <integer>) => (conn :: false-or(<connection>))
  with-lock (poller.%lock)
    let conn = element(poller.%waiting, fd, default: #f);
    if (conn)
      remove-key!(poller.%waiting, fd);
    end;
    conn
  end
end function;

// Return whether to continue, how many milliseconds to wait, and connections whose time is up.
define function prepare-to-wait
    (poller :: <poller>)
 => (running? :: <boolean>, timeout :: <integer>, expired :: <list>)
  let now = monotonic-milliseconds();
  let expired = #();
  with-lock (poller.%lock)
    let next-check = poller.%next-check;
    let return-idle? = poller.%return-idle?;
    poller.%return-idle? := #f;
    if (return-idle? | (next-check & next-check <= now))
      // This takes time in proportion to the number of connections, but isn't done often.
      next-check := #f;
      for (conn in poller.%waiting)
        let deadline = conn.%deadline;
        if (return-idle? & conn.%phase == #"idle")
          expired := pair(conn, expired);
        elseif (deadline)
          if (deadline <= now)
            expired := pair(conn, expired);
          elseif (~next-check | deadline < next-check)
            next-check := deadline;
          end;
        end;
      end;
      for (conn in expired)
        remove-key!(poller.%waiting, conn.%socket.socket-descriptor);
      end;
      poller.%next-check := next-check & max(next-check, now + $check-interval);
    end;
    values(poller.%running?,
           if (poller.%next-check) max(poller.%next-check - now, 0) else -1 end,
           expired)
  end
end function;


// --------------------------------------------------------------------------------
// Receiving and sending without waiting

// These avoid the call to `poll` that the sockets library makes first when there is a timeout.

// Receive what has already arrived, up to the space available in the buffer. Returns 0 if the
// client has closed its end, and #f if nothing has arrived, there is no space, or on an error.
define function try-receive
    (sock :: <client-socket>, buffer :: <socket-buffer>) => (nbytes :: false-or(<integer>))
  let data = buffer.buffer-data;
  let epos = buffer.buffer-epos;
  let space = data.size - epos;
  if (space > 0)
    let nbytes = with-object-byte-storage (address = data)
                   c-try-receive(sock.socket-descriptor, address, epos, space)
                 end;
    if (nbytes >= 0)
      buffer.buffer-epos := epos + nbytes;
      nbytes
    end
  end
end function;

// Return the number of bytes sent, which is 0 if there is an error.
define function try-send
    (sock :: <client-socket>, bytes :: <bytes>, bpos :: <integer>, epos :: <integer>)
 => (nbytes :: <integer>)
  let nbytes = with-object-byte-storage (address = bytes)
                 c-try-send(sock.socket-descriptor, address, bpos, epos - bpos)
               end;
  max(nbytes, 0)
end function;
