Module: toml-internals
Synopsis: The parser for TOML 1.1.0


// Parse a document. The strings in the result are encoded in UTF-8.
define function parse-toml
    (source :: type-union(<byte-string>, <stream>))
 => (table :: <string-table>, positions :: <toml-positions>)
  let contents = if (instance?(source, <stream>)) read-to-end(source) else source end;
  let text = if (instance?(contents, <byte-string>))
               contents
             else
               map-as(<byte-string>, curry(as, <byte-character>), contents)
             end;
  let invalid-pos = invalid-utf-8-position(text);
  if (invalid-pos)
    toml-error(text, invalid-pos, "invalid UTF-8");
  end;
  let positions = make(<toml-positions>, text: text);
  let parser = make(<parser>, text: text, positions: positions);
  values(parse-document(parser), positions)
end function;

define sealed class <parser> (<object>)
  constant slot %text :: <byte-string>, required-init-keyword: text:;
  constant slot %positions :: <toml-positions>, required-init-keyword: positions:;
  slot %pos :: <integer> = 0;
  slot %depth :: <integer> = 0; // The number of arrays and inline tables around %pos
end class;

// This is to signal an error instead of overflowing the stack.
define constant $maximum-depth :: <integer> = 200;

define constant $byte-order-mark :: <byte-string> = "\<ef>\<bb>\<bf>";


// --------------------------------------------------------------------------------
// Characters

// Return the character at the current position plus `offset`, or #f at the end.
define inline function peek-char
    (parser :: <parser>, #key offset :: <integer> = 0) => (char :: false-or(<byte-character>))
  let pos :: <integer> = parser.%pos + offset;
  pos < parser.%text.size & parser.%text[pos]
end function;

define inline function advance (parser :: <parser>, count :: <integer>) => ()
  parser.%pos := parser.%pos + count;
end function;

define function looking-at? (parser :: <parser>, string :: <byte-string>) => (match? :: <boolean>)
  iterate loop (i :: <integer> = 0)
    i == string.size | (peek-char(parser, offset: i) == string[i] & loop(i + 1))
  end
end function;

// Skip a string if it's next.
define function skip-string?
    (parser :: <parser>, string :: <byte-string>) => (skipped? :: <boolean>)
  if (looking-at?(parser, string))
    advance(parser, string.size);
    #t
  end
end function;

// Signal an error for what is at the current position.
define function syntax-error
    (parser :: <parser>, format-string :: <string>, #rest format-arguments)
 => (will-never-return :: <bottom>)
  apply(toml-error, parser.%text, parser.%pos, format-string, format-arguments)
end function;

define function expected-error
    (parser :: <parser>, expected :: <string>) => (will-never-return :: <bottom>)
  let char = peek-char(parser);
  syntax-error(parser, "expected %s but found %s", expected,
               select (char)
                 #f => "the end of the document";
                 '\n' => "the end of the line";
                 '\r' =>
                   if (looking-at?(parser, "\r\n"))
                     "the end of the line"
                   else
                     "a carriage return"
                   end;
                 otherwise =>
                   if (char >= ' ' & char < '\<7f>')
                     format-to-string("'%c'", char)
                   else
                     "another character"
                   end;
               end)
end function;

define function control-character? (char :: <byte-character>) => (control? :: <boolean>)
  (char < ' ' & char ~== '\t') | char == '\<7f>'
end function;

define function skip-blanks (parser :: <parser>) => ()
  while (peek-char(parser) == ' ' | peek-char(parser) == '\t')
    advance(parser, 1);
  end;
end function;

define function skip-newline? (parser :: <parser>) => (skipped? :: <boolean>)
  skip-string?(parser, "\n") | skip-string?(parser, "\r\n")
end function;

define function skip-comment (parser :: <parser>) => ()
  if (peek-char(parser) == '#')
    iterate loop ()
      let char = peek-char(parser);
      if (char & ~looking-at?(parser, "\n") & ~looking-at?(parser, "\r\n"))
        if (control-character?(char))
          syntax-error(parser, "control characters are not allowed in comments");
        end;
        advance(parser, 1);
        loop();
      end;
    end;
  end;
end function;

// Skip whitespace, comments and line ends, inside an array or inline table.
define function skip-space (parser :: <parser>) => ()
  iterate loop ()
    skip-blanks(parser);
    skip-comment(parser);
    if (skip-newline?(parser))
      loop();
    end;
  end;
end function;


// --------------------------------------------------------------------------------
// Tables and keys

define function parse-document (parser :: <parser>) => (table :: <string-table>)
  let positions = parser.%positions;
  let root = make-table(positions, #"header");
  skip-string?(parser, $byte-order-mark);
  iterate loop (table :: <string-table> = root)
    skip-blanks(parser);
    let next = select (peek-char(parser))
                 #f, '#', '\n', '\r' =>
                   table;
                 '[' =>
                   parse-header(parser, root);
                 otherwise =>
                   parse-key-and-value(parser, table);
                   table;
               end;
    skip-blanks(parser);
    skip-comment(parser);
    if (peek-char(parser))
      if (~skip-newline?(parser))
        expected-error(parser, "the end of the line");
      end;
      loop(next);
    end;
  end;
  root
end function;

// Return the table to which the values that follow the header should be added.
define function parse-header
    (parser :: <parser>, root :: <string-table>) => (table :: <string-table>)
  let array? = skip-string?(parser, "[[");
  if (~array?)
    advance(parser, 1);
  end;
  skip-blanks(parser);
  let keys = parse-keys(parser);
  if (~skip-string?(parser, if (array?) "]]" else "]" end))
    expected-error(parser, if (array?) "']]'" else "']'" end);
  end;
  if (array?)
    define-table-array-element(parser.%positions, root, keys)
  else
    define-table(parser.%positions, root, keys)
  end
end function;

define function parse-key-and-value (parser :: <parser>, table :: <string-table>) => ()
  let keys = parse-keys(parser);
  if (~skip-string?(parser, "="))
    expected-error(parser, "'='");
  end;
  skip-blanks(parser);
  define-value(parser.%positions, table, keys, parse-value(parser));
end function;

// Parse one or more parts of a key separated by dots, and any whitespace after them.
define function parse-keys (parser :: <parser>) => (keys :: <sequence>)
  let keys = make(<stretchy-vector>);
  iterate loop ()
    skip-blanks(parser);
    let pos = parser.%pos;
    add!(keys, make(<key>, name: parse-key-part(parser), pos: pos));
    skip-blanks(parser);
    if (skip-string?(parser, "."))
      loop();
    end;
  end;
  keys
end function;

define function parse-key-part (parser :: <parser>) => (name :: <byte-string>)
  select (peek-char(parser))
    '"' => parse-basic-string(parser);
    '\'' => parse-literal-string(parser);
    otherwise =>
      let bpos = parser.%pos;
      while (bare-key-character?(peek-char(parser)))
        advance(parser, 1);
      end;
      if (parser.%pos == bpos)
        expected-error(parser, "a key");
      end;
      copy-sequence(parser.%text, start: bpos, end: parser.%pos)
  end
end function;

define function bare-key-character?
    (char :: false-or(<byte-character>)) => (bare-key? :: <boolean>)
  char & (alphanumeric?(char) | char == '-' | char == '_')
end function;


// --------------------------------------------------------------------------------
// Values

define function parse-value (parser :: <parser>) => (value :: <object>)
  select (peek-char(parser))
    '"' =>
      if (looking-at?(parser, "\"\"\""))
        parse-multi-line-basic-string(parser)
      else
        parse-basic-string(parser)
      end;
    '\'' =>
      if (looking-at?(parser, "'''"))
        parse-multi-line-literal-string(parser)
      else
        parse-literal-string(parser)
      end;
    '[' => parse-array(parser);
    '{' => parse-inline-table(parser);
    otherwise => parse-simple-value(parser);
  end
end function;

define function call-with-more-depth (parser :: <parser>, fn :: <function>) => (value :: <object>)
  if (parser.%depth == $maximum-depth)
    syntax-error(parser, "arrays and tables are nested more than %d deep", $maximum-depth);
  end;
  parser.%depth := parser.%depth + 1;
  let value = fn();
  parser.%depth := parser.%depth - 1;
  value
end function;

// Parse what is between brackets of some kind, separated by commas.
define function parse-items
    (parser :: <parser>, close :: <byte-string>, parse-item :: <function>) => ()
  advance(parser, 1);           // The open bracket
  iterate loop ()
    skip-space(parser);
    if (~skip-string?(parser, close))
      parse-item();
      skip-space(parser);
      if (skip-string?(parser, ","))
        loop();
      elseif (~skip-string?(parser, close))
        expected-error(parser, format-to-string("',' or '%s'", close));
      end;
    end;
  end;
end function;

define function parse-array (parser :: <parser>) => (array :: <simple-object-vector>)
  let items = make(<stretchy-vector>);
  call-with-more-depth(parser,
                       method ()
                         parse-items(parser, "]",
                                     method ()
                                       add!(items, parse-value(parser));
                                     end);
                       end);
  as(<simple-object-vector>, items)
end function;

define function parse-inline-table (parser :: <parser>) => (table :: <string-table>)
  let table = make-table(parser.%positions, #"header");
  call-with-more-depth(parser,
                       method ()
                         parse-items(parser, "}",
                                     method ()
                                       parse-key-and-value(parser, table);
                                     end);
                       end);
  parser.%positions.%tables[table].%kind := #"inline";
  table
end function;

// Parse a value that has neither quotes nor brackets.
define function parse-simple-value (parser :: <parser>) => (value :: <object>)
  let text = parser.%text;
  let bpos = parser.%pos;
  local method token-end (pos :: <integer>) => (epos :: <integer>)
          if (pos < text.size & (alphanumeric?(text[pos]) | member?(text[pos], "+-_.:")))
            token-end(pos + 1)
          else
            pos
          end
        end,
        method digit-at? (pos :: <integer>) => (digit? :: <boolean>)
          pos < text.size & decimal-digit?(text[pos])
        end;
  let epos = token-end(bpos);
  // A date and a time may be separated by one space.
  if (epos == bpos + 10 & text[bpos + 4] == '-' & text[bpos + 7] == '-'
        & epos < text.size & text[epos] == ' ' & digit-at?(epos + 1))
    epos := token-end(epos + 1);
  end;
  let token = copy-sequence(text, start: bpos, end: epos);
  let value = select (token by \=)
                "" => expected-error(parser, "a value");
                "true" => #t;
                "false" => #f;
                otherwise =>
                  block ()
                    parse-toml-integer(token)
                      | parse-toml-float(token)
                      | parse-toml-time(token)
                      | syntax-error(parser, "invalid value: %s", token)
                  exception (err :: <value-range-error>)
                    syntax-error(parser, "%s: %s", err, token)
                  end;
              end;
  parser.%pos := epos;
  value
end function;


// --------------------------------------------------------------------------------
// Strings

define function parse-literal-string (parser :: <parser>) => (string :: <byte-string>)
  advance(parser, 1);
  let bpos = parser.%pos;
  while (peek-char(parser) ~== '\'')
    check-string-character(parser);
    advance(parser, 1);
  end;
  advance(parser, 1);
  copy-sequence(parser.%text, start: bpos, end: parser.%pos - 1)
end function;

define function parse-basic-string (parser :: <parser>) => (string :: <byte-string>)
  advance(parser, 1);
  let output = make(<byte-string-stream>, direction: #"output");
  iterate loop ()
    let char = peek-char(parser);
    if (char == '\\')
      parse-escape(parser, output);
      loop();
    elseif (char ~== '"')
      check-string-character(parser);
      write-element(output, char);
      advance(parser, 1);
      loop();
    end;
  end;
  advance(parser, 1);
  output.stream-contents
end function;

// Signal an error if what is next can't be in a string that's all on one line.
define function check-string-character (parser :: <parser>) => ()
  let char = peek-char(parser);
  if (~char | char == '\n' | looking-at?(parser, "\r\n"))
    expected-error(parser, "a closing quote");
  elseif (control-character?(char))
    syntax-error(parser, "control characters are not allowed in strings");
  end;
end function;

define function parse-multi-line-literal-string (parser :: <parser>) => (string :: <byte-string>)
  parse-multi-line-string(parser, '\'', method (output) #f end)
end function;

define function parse-multi-line-basic-string (parser :: <parser>) => (string :: <byte-string>)
  parse-multi-line-string(parser, '"',
                          method (output)
                            if (peek-char(parser) == '\\')
                              if (~skip-escaped-newline?(parser))
                                parse-escape(parser, output);
                              end;
                              #t
                            end
                          end)
end function;

// Parse a string that starts and ends with three of `quote`. `parse-special` may handle what is
// next, and says whether it did. Every line end becomes LF.
define function parse-multi-line-string
    (parser :: <parser>, quote :: <byte-character>, parse-special :: <function>)
 => (string :: <byte-string>)
  let bpos = parser.%pos;
  let output = make(<byte-string-stream>, direction: #"output");
  advance(parser, 3);
  skip-newline?(parser);
  iterate loop ()
    let char = peek-char(parser);
    if (~char)
      parser.%pos := bpos;
      syntax-error(parser, "this string has no closing quotes");
    elseif (char == quote)
      // The string may end with one or two quotes, just before the closing ones.
      let count = iterate count-quotes (count :: <integer> = 1)
                    if (count < 5 & peek-char(parser, offset: count) == quote)
                      count-quotes(count + 1)
                    else
                      count
                    end
                  end;
      advance(parser, count);
      for (i from 0 below if (count < 3) count else count - 3 end)
        write-element(output, quote);
      end;
      if (count < 3)
        loop();
      end;
    elseif (parse-special(output))
      loop();
    elseif (skip-newline?(parser))
      write-element(output, '\n');
      loop();
    else
      check-string-character(parser);
      write-element(output, char);
      advance(parser, 1);
      loop();
    end;
  end;
  output.stream-contents
end function;

// If there is a backslash at the end of a line, skip it and all the whitespace that follows.
define function skip-escaped-newline? (parser :: <parser>) => (skipped? :: <boolean>)
  let bpos = parser.%pos;
  advance(parser, 1);
  skip-blanks(parser);
  if (skip-newline?(parser))
    iterate loop ()
      skip-blanks(parser);
      if (skip-newline?(parser))
        loop();
      end;
    end;
    #t
  else
    parser.%pos := bpos;
    #f
  end
end function;

define function parse-escape (parser :: <parser>, output :: <stream>) => ()
  let char = peek-char(parser, offset: 1);
  local method write-code-point (count :: <integer>) => ()
          write-utf-8(output, parse-code-point(parser, count));
          advance(parser, count);
        end;
  select (char)
    '"', '\\' => write-element(output, char);
    'b' => write-element(output, '\b');
    'e' => write-element(output, '\e');
    'f' => write-element(output, '\f');
    'n' => write-element(output, '\n');
    'r' => write-element(output, '\r');
    't' => write-element(output, '\t');
    'x' => write-code-point(2);
    'u' => write-code-point(4);
    'U' => write-code-point(8);
    otherwise => syntax-error(parser, "invalid escape sequence");
  end;
  advance(parser, 2);
end function;

// Parse the digits of an escape sequence that starts at the current position.
define function parse-code-point
    (parser :: <parser>, count :: <integer>) => (code :: <integer>)
  let code :: <integer> = 0;
  for (i :: <integer> from 2 below count + 2)
    let char = peek-char(parser, offset: i);
    let digit = char & digit-value(char, 16);
    if (~digit)
      syntax-error(parser, "this escape sequence must have %d hexadecimal digits", count);
    end;
    code := code * 16 + digit;
  end;
  if (code > #x10FFFF | (#xD800 <= code & code <= #xDFFF))
    syntax-error(parser, "invalid Unicode character in escape sequence");
  end;
  code
end function;

define function write-utf-8 (output :: <stream>, code :: <integer>) => ()
  local method write-byte (byte :: <integer>) => ()
          write-element(output, as(<byte-character>, byte));
        end,
        // Write the six bits that are `shift` bits from the right.
        method write-continuation (shift :: <integer>) => ()
          write-byte(logior(#x80, logand(ash(code, -shift), #x3F)));
        end;
  case
    code < #x80 =>
      write-byte(code);
    code < #x800 =>
      write-byte(logior(#xC0, ash(code, -6)));
      write-continuation(0);
    code < #x10000 =>
      write-byte(logior(#xE0, ash(code, -12)));
      write-continuation(6);
      write-continuation(0);
    otherwise =>
      write-byte(logior(#xF0, ash(code, -18)));
      write-continuation(12);
      write-continuation(6);
      write-continuation(0);
  end;
end function;
