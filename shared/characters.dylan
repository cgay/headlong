Module: http-shared-internals
Synopsis: Character classes, and functions on ranges of bytes


define constant $cr :: <byte> = as(<integer>, '\r');
define constant $lf :: <byte> = as(<integer>, '\n');
define constant $space :: <byte> = as(<integer>, ' ');
define constant $tab :: <byte> = as(<integer>, '\t');
define constant $colon :: <byte> = as(<integer>, ':');
define constant $comma :: <byte> = as(<integer>, ',');

// Character classes, one bit for each.
define constant $token-char  :: <integer> = 1;  // RFC 9110, section 5.6.2
define constant $field-char  :: <integer> = 2;  // Anything allowed in a field value
define constant $target-char :: <integer> = 4;  // Anything allowed in a request target
define constant $host-char   :: <integer> = 8;  // RFC 3986, reg-name
define constant $digit-char  :: <integer> = 16;
define constant $hex-char    :: <integer> = 32;
define constant $alpha-char  :: <integer> = 64;

define function make-character-classes () => (classes :: <byte-vector>)
  let classes = make(<byte-vector>, size: 256, fill: 0);
  local
    method add (class :: <integer>, chars :: <string>)
      for (char in chars)
        let code = as(<integer>, char);
        classes[code] := logior(classes[code], class);
      end;
    end,
    method add-range (class :: <integer>, first :: <integer>, last :: <integer>)
      for (code from first to last)
        classes[code] := logior(classes[code], class);
      end;
    end;
  let digits = "0123456789";
  let letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
  add($digit-char, digits);
  add($alpha-char, letters);
  add($hex-char, digits);
  add($hex-char, "abcdefABCDEF");
  add($token-char, digits);
  add($token-char, letters);
  add($token-char, "!#$%&'*+-.^_`|~");
  add($host-char, digits);
  add($host-char, letters);
  add($host-char, "-._~!$&'()*+,;=%");
  // All visible ASCII, space, tab, and the bytes that aren't ASCII. Not other controls.
  add-range($field-char, #x20, #x7e);
  add-range($field-char, #x80, #xff);
  add($field-char, "\t");
  // Visible ASCII except '#', since a fragment must not be sent. This allows some characters
  // that RFC 3986 does not, such as '|', because browsers send them.
  add-range($target-char, #x21, #x22);
  add-range($target-char, #x24, #x7e);
  classes
end function;

define constant $character-classes :: <byte-vector> = make-character-classes();

define inline function char-in-class?
    (byte :: <byte>, class :: <integer>) => (in-class? :: <boolean>)
  let classes :: <integer> = $character-classes[byte];
  logand(classes, class) ~== 0
end function;

// Whether a character may be in a token, such as the name of a field.
define function token-character? (char :: <byte-character>) => (token? :: <boolean>)
  char-in-class?(as(<integer>, char), $token-char)
end function;

define inline function blank?
    (byte :: <byte>) => (blank? :: <boolean>)
  byte == $space | byte == $tab
end function;

// Return the index of the first byte at or after `bpos` that isn't in `class`. No class
// includes CR or LF, so in a complete line this can't pass the end of the line.
define function skip-class
    (data :: <byte-vector>, bpos :: <integer>, class :: <integer>) => (pos :: <integer>)
  iterate loop (pos :: <integer> = bpos)
    if (char-in-class?(data[pos], class))
      loop(pos + 1)
    else
      pos
    end
  end
end function;

define function skip-blanks
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => (pos :: <integer>)
  iterate loop (pos :: <integer> = bpos)
    if (pos < epos & blank?(data[pos]))
      loop(pos + 1)
    else
      pos
    end
  end
end function;

define function trim-blanks
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => (epos :: <integer>)
  iterate loop (epos :: <integer> = epos)
    if (epos > bpos & blank?(data[epos - 1]))
      loop(epos - 1)
    else
      epos
    end
  end
end function;

define function copy-to-string
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>)
 => (string :: <byte-string>)
  let string :: <byte-string> = make(<byte-string>, size: epos - bpos);
  copy-bytes(string, 0, data, bpos, epos - bpos);
  string
end function;

define inline function byte-lowercase (byte :: <integer>) => (byte :: <integer>)
  if (byte >= 65 & byte <= 90) byte + 32 else byte end
end function;

define inline function char-code (string :: <byte-string>, index :: <integer>)
 => (code :: <integer>)
  as(<integer>, string[index])
end function;

// Whether the bytes are exactly those of `string`.
define function bytes-equal?
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>, string :: <byte-string>)
 => (equal? :: <boolean>)
  let count :: <integer> = string.size;
  epos - bpos == count
    & iterate loop (i :: <integer> = 0)
        i == count
          | (data[bpos + i] == char-code(string, i) & loop(i + 1))
      end
end function;

// Like bytes-equal? but ignores the case of ASCII letters.
define function bytes-equal-ic?
    (data :: <byte-vector>, bpos :: <integer>, epos :: <integer>, string :: <byte-string>)
 => (equal? :: <boolean>)
  let count :: <integer> = string.size;
  epos - bpos == count
    & iterate loop (i :: <integer> = 0)
        i == count
          | (byte-lowercase(data[bpos + i]) == byte-lowercase(char-code(string, i))
               & loop(i + 1))
      end
end function;

// Call `fn(bpos, epos)` for each element of a comma-separated list, without the blanks
// around it. The element may be empty.
define function do-list-elements
    (fn :: <function>, data :: <byte-vector>, bpos :: <integer>, epos :: <integer>) => ()
  iterate loop (start :: <integer> = bpos, pos :: <integer> = bpos)
    if (pos == epos | data[pos] == $comma)
      let element-bpos = skip-blanks(data, start, pos);
      fn(element-bpos, trim-blanks(data, element-bpos, pos));
      if (pos < epos)
        loop(pos + 1, pos + 1);
      end;
    else
      loop(start, pos + 1)
    end
  end;
end function;
