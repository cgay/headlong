Module: http-server-internals
Synopsis: Threads that serve connections


// A worker serves a connection for as long as there is something to do, and then gives it to the
// poller. So there can be many more connections than workers, which
// are started when they're needed.
define sealed class <worker-pool> (<object>)
  constant slot %maximum :: <integer>, required-init-keyword: maximum:;
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  slot %work-available :: <notification>;
  constant slot %queue :: <deque> = make(<deque>);
  // The size of the queue. Workers look at this without the lock, for a hint.
  slot %queue-size :: <integer> = 0;
  slot %worker-count :: <integer> = 0;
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
    if (pool.%idle-count > pool.%queue-size | pool.%worker-count == pool.%maximum)
      enqueue(pool, conn);
    else
      new-worker? := #t;
      pool.%worker-count := pool.%worker-count + 1;
    end;
  end;
  if (new-worker?)
    block ()
      make(<thread>, name: "HTTP worker", function: curry(run-worker, pool, serve, conn));
    exception (err :: <error>)
      // The system may have a lower limit on threads.
      with-lock (pool.%lock)
        pool.%worker-count := pool.%worker-count - 1;
        if (pool.%worker-count > 0)
          enqueue(pool, conn);
        else
          error(err);
        end;
      end;
    end;
  end;
end function;

// The lock must be held.
define function enqueue (pool :: <worker-pool>, conn :: <connection>) => ()
  push-last(pool.%queue, conn);
  pool.%queue-size := pool.%queue-size + 1;
  if (pool.%idle-count > 0)
    release(pool.%work-available);
  end;
end function;

// Return whether there are connections that no worker is free to serve.
define inline function work-waiting? (pool :: <worker-pool>) => (waiting? :: <boolean>)
  pool.%queue-size > pool.%idle-count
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
    while (pool.%queue-size == 0 & ~pool.%stopping?)
      wait-for(pool.%work-available);
    end;
    pool.%idle-count := pool.%idle-count - 1;
    if (pool.%queue-size > 0)
      pool.%queue-size := pool.%queue-size - 1;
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
