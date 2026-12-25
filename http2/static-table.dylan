Module: http2-internals
Synopsis: The static table for header compression (RFC 7541, appendix A)


// Pairs of a name and a value. The index of the first is 1 when it's encoded.
define constant $static-table :: <simple-object-vector>
  = #[#(":authority" . ""),
       #(":method" . "GET"),
       #(":method" . "POST"),
       #(":path" . "/"),
       #(":path" . "/index.html"),
       #(":scheme" . "http"),
       #(":scheme" . "https"),
       #(":status" . "200"),
       #(":status" . "204"),
       #(":status" . "206"),
       #(":status" . "304"),
       #(":status" . "400"),
       #(":status" . "404"),
       #(":status" . "500"),
       #("accept-charset" . ""),
       #("accept-encoding" . "gzip, deflate"),
       #("accept-language" . ""),
       #("accept-ranges" . ""),
       #("accept" . ""),
       #("access-control-allow-origin" . ""),
       #("age" . ""),
       #("allow" . ""),
       #("authorization" . ""),
       #("cache-control" . ""),
       #("content-disposition" . ""),
       #("content-encoding" . ""),
       #("content-language" . ""),
       #("content-length" . ""),
       #("content-location" . ""),
       #("content-range" . ""),
       #("content-type" . ""),
       #("cookie" . ""),
       #("date" . ""),
       #("etag" . ""),
       #("expect" . ""),
       #("expires" . ""),
       #("from" . ""),
       #("host" . ""),
       #("if-match" . ""),
       #("if-modified-since" . ""),
       #("if-none-match" . ""),
       #("if-range" . ""),
       #("if-unmodified-since" . ""),
       #("last-modified" . ""),
       #("link" . ""),
       #("location" . ""),
       #("max-forwards" . ""),
       #("proxy-authenticate" . ""),
       #("proxy-authorization" . ""),
       #("range" . ""),
       #("referer" . ""),
       #("refresh" . ""),
       #("retry-after" . ""),
       #("server" . ""),
       #("set-cookie" . ""),
       #("strict-transport-security" . ""),
       #("transfer-encoding" . ""),
       #("user-agent" . ""),
       #("vary" . ""),
       #("via" . ""),
       #("www-authenticate" . "")];

define constant $static-count :: <integer> = 61;

// Maps each name in the table to the index of the first field with it. Those with the same name
// are next to each other.
define constant $static-indexes :: <string-table> = make(<string-table>);

for (i from $static-count - 1 to 0 by -1)
  $static-indexes[$static-table[i].head] := i;
end;
