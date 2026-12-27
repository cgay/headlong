Module: http-server-internals
Synopsis: Threads that serve connections


// A worker serves a connection for as long as there is something to do, and then gives it to the
// poller. So there can be many more connections than workers, which are started when they're
// needed.
//
// There are two pools. The one for HTTP/2 only reads frames, and never waits for a client. The
// main one does everything else.
define sealed class <worker-pool> (<object>)
  constant slot %maximum :: <integer>, required-init-keyword: maximum:;
  // Called with each thing to work on, by one of the workers. It must handle any error.
  constant slot %serve :: <function>, required-init-keyword: serve:;
  constant slot %lock :: <simple-lock> = make(<simple-lock>);
  slot %work-available :: <notification>;
  constant slot %queue :: <deque> = make(<deque>);
  // The size of the queue. Workers look at this without the lock, for a hint.
  slot %queue-size :: <integer> = 0;
  slot %worker-count :: <integer> = 0;
  // Workers that are waiting for work, or have been released but not yet run.
  slot %idle-count :: <integer> = 0;
  slot %stopping? :: <boolean> = #f;
  // In the pool for HTTP/2, how many workers are handling requests. See run-directly.
  slot %direct-count :: <integer> = 0;
end class;

define method initialize (pool :: <worker-pool>, #key) => ()
  next-method();
  pool.%work-available := make(<notification>, lock: pool.%lock);
end method;

define function add-work (pool :: <worker-pool>, work :: <object>) => ()
  let new-worker? = #f;
  with-lock (pool.%lock)
    if (pool.%idle-count > pool.%queue-size | pool.%worker-count == pool.%maximum)
      enqueue(pool, work);
    else
      new-worker? := #t;
      pool.%worker-count := pool.%worker-count + 1;
    end;
  end;
  if (new-worker?)
    let err = block ()
                make(<thread>, name: "HTTP worker", function: curry(run-worker, pool, work));
                #f
              exception (err :: <error>)
                err
              end;
    // The system may have a lower limit on threads. Don't signal the error with the lock held,
    // because the body of an exception clause runs before the lock is released.
    if (err & ~enqueue-if-workers(pool, work))
      error(err);
    end;
  end;
end function;

// A worker couldn't be started. Leave the work for the others, unless there are none.
define function enqueue-if-workers
    (pool :: <worker-pool>, work :: <object>) => (enqueued? :: <boolean>)
  with-lock (pool.%lock)
    pool.%worker-count := pool.%worker-count - 1;
    if (pool.%worker-count > 0)
      enqueue(pool, work);
      #t
    end
  end
end function;

// The lock must be held.
define function enqueue (pool :: <worker-pool>, work :: <object>) => ()
  push-last(pool.%queue, work);
  pool.%queue-size := pool.%queue-size + 1;
  if (pool.%idle-count > 0)
    release(pool.%work-available);
  end;
end function;

// Return whether there is anything that no worker is free to do.
define inline function work-waiting? (pool :: <worker-pool>) => (waiting? :: <boolean>)
  pool.%queue-size > pool.%idle-count
end function;

define function run-worker (pool :: <worker-pool>, work :: <object>) => ()
  let serve = pool.%serve;
  iterate loop (work :: <object> = work)
    if (work)
      serve(work);
      loop(next-work(pool));
    end;
  end;
end function;

// Returns #f if the worker should exit.
define function next-work (pool :: <worker-pool>) => (work :: <object>)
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
