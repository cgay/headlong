Module: toml-internals
Synopsis: The condition class, and positions in a document


// The document is invalid.
define sealed class <toml-error> (<simple-error>)
  constant slot %line :: <integer>, required-init-keyword: line:;
  constant slot %column :: <integer>, required-init-keyword: column:;
end class;

define function toml-error-line (err :: <toml-error>) => (line :: <integer>)
  err.%line
end function;

define function toml-error-column (err :: <toml-error>) => (column :: <integer>)
  err.%column
end function;

// Signal an error for what is at `pos` in `text`.
define function toml-error
    (text :: <byte-string>, pos :: <integer>, format-string :: <string>, #rest format-arguments)
 => (will-never-return :: <bottom>)
  let (line, column) = line-and-column(text, pos);
  error(make(<toml-error>,
             line: line,
             column: column,
             format-string: concatenate("line %d, column %d: ", format-string),
             format-arguments: concatenate(list(line, column), format-arguments)))
end function;

// Both numbers start from 1. The column counts characters, not bytes. This is slow, but it's
// needed only for errors.
define function line-and-column
    (text :: <byte-string>, pos :: <integer>) => (line :: <integer>, column :: <integer>)
  iterate loop (i :: <integer> = 0, line :: <integer> = 1, column :: <integer> = 1)
    if (i >= pos | i >= text.size)
      values(line, column)
    elseif (text[i] == '\n')
      loop(i + 1, line + 1, 1)
    elseif (continuation-byte?(as(<integer>, text[i])))
      loop(i + 1, line, column)
    else
      loop(i + 1, line, column + 1)
    end
  end
end function;

define inline function continuation-byte? (byte :: <integer>) => (continuation? :: <boolean>)
  logand(byte, #b11000000) == #b10000000
end function;

// Return the index of the first byte that isn't part of valid UTF-8 (RFC 3629), or #f.
define function invalid-utf-8-position
    (text :: <byte-string>) => (pos :: false-or(<integer>))
  local method byte-in? (i :: <integer>, low :: <integer>, high :: <integer>)
          i < text.size
            & begin
                let byte = as(<integer>, text[i]);
                low <= byte & byte <= high
              end
        end;
  iterate loop (i :: <integer> = 0)
    if (i < text.size)
      let byte = as(<integer>, text[i]);
      // The number of bytes in the character. Those after the first are from #x80 to #xBF, but
      // for some first bytes the second is more restricted.
      let count
        = if (byte < #x80)
            1
          elseif (#xC2 <= byte & byte <= #xDF)
            byte-in?(i + 1, #x80, #xBF) & 2
          elseif (#xE0 <= byte & byte <= #xEF)
            byte-in?(i + 1,
                     if (byte == #xE0) #xA0 else #x80 end,
                     if (byte == #xED) #x9F else #xBF end)
              & byte-in?(i + 2, #x80, #xBF)
              & 3
          elseif (#xF0 <= byte & byte <= #xF4)
            byte-in?(i + 1,
                     if (byte == #xF0) #x90 else #x80 end,
                     if (byte == #xF4) #x8F else #xBF end)
              & byte-in?(i + 2, #x80, #xBF)
              & byte-in?(i + 3, #x80, #xBF)
              & 4
          end;
      if (count) loop(i + count) else i end
    end
  end
end function;
