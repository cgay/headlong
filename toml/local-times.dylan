Module: toml-internals
Synopsis: Dates and times that aren't in any particular time zone


define sealed class <local-date> (<object>)
  constant slot %year :: <integer>, required-init-keyword: year:;
  constant slot %month :: <integer>, required-init-keyword: month:;
  constant slot %day :: <integer>, required-init-keyword: day:;
end class;

define function local-date-year (date :: <local-date>) => (year :: <integer>)
  date.%year
end function;

define function local-date-month (date :: <local-date>) => (month :: <integer>)
  date.%month
end function;

define function local-date-day (date :: <local-date>) => (day :: <integer>)
  date.%day
end function;

define method \= (date1 :: <local-date>, date2 :: <local-date>) => (equal? :: <boolean>)
  date1.%year == date2.%year & date1.%month == date2.%month & date1.%day == date2.%day
end method;

define sealed class <local-time> (<object>)
  constant slot %hour :: <integer>, required-init-keyword: hour:;
  constant slot %minute :: <integer>, required-init-keyword: minute:;
  constant slot %second :: <integer> = 0, init-keyword: second:;
  constant slot %microsecond :: <integer> = 0, init-keyword: microsecond:;
end class;

define function local-time-hour (time :: <local-time>) => (hour :: <integer>)
  time.%hour
end function;

define function local-time-minute (time :: <local-time>) => (minute :: <integer>)
  time.%minute
end function;

define function local-time-second (time :: <local-time>) => (second :: <integer>)
  time.%second
end function;

define function local-time-microsecond (time :: <local-time>) => (microsecond :: <integer>)
  time.%microsecond
end function;

define method \= (time1 :: <local-time>, time2 :: <local-time>) => (equal? :: <boolean>)
  time1.%hour == time2.%hour
    & time1.%minute == time2.%minute
    & time1.%second == time2.%second
    & time1.%microsecond == time2.%microsecond
end method;

define sealed class <local-date-time> (<object>)
  constant slot %date :: <local-date>, required-init-keyword: date:;
  constant slot %time :: <local-time>, required-init-keyword: time:;
end class;

define function local-date-time-date (date-time :: <local-date-time>) => (date :: <local-date>)
  date-time.%date
end function;

define function local-date-time-time (date-time :: <local-date-time>) => (time :: <local-time>)
  date-time.%time
end function;

define method \= (dt1 :: <local-date-time>, dt2 :: <local-date-time>) => (equal? :: <boolean>)
  dt1.%date = dt2.%date & dt1.%time = dt2.%time
end method;

// These are printed in the same format as in TOML, for example by "%s".

define constant <local> = type-union(<local-date>, <local-time>, <local-date-time>);

define method print-object (object :: <local>, stream :: <stream>) => ()
  if (*print-escape?*)
    printing-object (object, stream)
      write-local(object, stream);
    end;
  else
    write-local(object, stream);
  end;
end method;

define method write-local (date :: <local-date>, stream :: <stream>) => ()
  format(stream, "%s-%s-%s", pad-integer(date.%year, 4), pad-integer(date.%month, 2),
         pad-integer(date.%day, 2));
end method;

define method write-local (time :: <local-time>, stream :: <stream>) => ()
  format(stream, "%s:%s:%s", pad-integer(time.%hour, 2), pad-integer(time.%minute, 2),
         pad-integer(time.%second, 2));
  if (time.%microsecond ~== 0)
    format(stream, ".%s", pad-integer(time.%microsecond, 6));
  end;
end method;

define method write-local (date-time :: <local-date-time>, stream :: <stream>) => ()
  write-local(date-time.%date, stream);
  write(stream, "T");
  write-local(date-time.%time, stream);
end method;

define function pad-integer (n :: <integer>, width :: <integer>) => (digits :: <string>)
  integer-to-string(n, size: width)
end function;
