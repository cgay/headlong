Module: http-server-internals
Synopsis: Threads that serve connections


// Each worker serves one connection at a time, for as long as that is open, so there must be as
// many workers as open connections. They are started when they're needed, and then reused.
//
// TODO: Give idle connections to a poller, so that a fixed number of workers is enough. That
// should affect only this file and serve-connection.
define sealed class <worker-pool> (<object>)
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  slot %work-available :: <notification>;
  constant slot %queue :: <deque> = make(<deque>);
  // Workers that are waiting for a connection, or have been released but not yet run.
  slot %idle-count :: <integer> = 0;
  slot %stopping? :: <boolean> = #f;
end class;

define method initialize (pool :: <worker-pool>, #key) => ()
  next-method();
  pool.%work-available := make(<notification>, lock: pool.%lock);
end method;

// Have a worker call `serve(conn)`. That must handle any error.
define function add-work
    (pool :: <worker-pool>, serve :: <function>, conn :: <connection>) => ()
  let new-worker? = #f;
  with-lock (pool.%lock)
    if (pool.%idle-count > pool.%queue.size)
      push-last(pool.%queue, conn);
      release(pool.%work-available);
    else
      new-worker? := #t;
    end;
  end;
  if (new-worker?)
    make(<thread>, name: "HTTP worker", function: curry(run-worker, pool, serve, conn));
  end;
end function;

define function run-worker
    (pool :: <worker-pool>, serve :: <function>, conn :: <connection>) => ()
  iterate loop (conn :: false-or(<connection>) = conn)
    if (conn)
      serve(conn);
      loop(next-work(pool));
    end;
  end;
end function;

// Returns #f if the worker should exit.
define function next-work (pool :: <worker-pool>) => (conn :: false-or(<connection>))
  with-lock (pool.%lock)
    pool.%idle-count := pool.%idle-count + 1;
    while (empty?(pool.%queue) & ~pool.%stopping?)
      wait-for(pool.%work-available);
    end;
    pool.%idle-count := pool.%idle-count - 1;
    if (~empty?(pool.%queue))
      pop(pool.%queue)
    end
  end
end function;

// Make workers exit when there's nothing left to do.
define function stop-workers (pool :: <worker-pool>) => ()
  with-lock (pool.%lock)
    pool.%stopping? := #t;
    release-all(pool.%work-available);
  end;
end function;
