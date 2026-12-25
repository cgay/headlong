Module: toml-internals
Synopsis: Converting decimal numbers to floating point

// Open Dylan doesn't have a function for this. This one always returns the nearest number, by
// using exact integer arithmetic. It never does any floating point operation, because Open Dylan
// signals errors for those that overflow or underflow. It isn't fast, but that doesn't matter for
// configuration files.


// Natural numbers of any size. The digits are in base 2^28, the least significant first, and the
// last is never 0. These are modified in place.
define constant <bignum> = <stretchy-object-vector>;

define constant $limb-bits :: <integer> = 28;
define constant $limb-mask :: <integer> = ash(1, $limb-bits) - 1;

// Set `n` to n * factor + addend. The arguments must be less than 2^28.
define function bignum-multiply-add!
    (n :: <bignum>, factor :: <integer>, addend :: <integer>) => ()
  let carry :: <integer> = addend;
  for (i :: <integer> from 0 below n.size)
    let limb :: <integer> = n[i];
    let product = limb * factor + carry;
    n[i] := logand(product, $limb-mask);
    carry := ash(product, -$limb-bits);
  end;
  if (carry > 0)
    add!(n, carry);
  end;
end function;

define function bignum-shift-left! (n :: <bignum>, count :: <integer>) => ()
  if (~empty?(n))
    let (limb-count, bit-count) = floor/(count, $limb-bits);
    bignum-multiply-add!(n, ash(1, bit-count), 0);
    if (limb-count > 0)
      let old-size = n.size;
      n.size := old-size + limb-count;
      for (i :: <integer> from old-size - 1 to 0 by -1)
        n[i + limb-count] := n[i];
      end;
      for (i :: <integer> from 0 below limb-count)
        n[i] := 0;
      end;
    end;
  end;
end function;

// Return the number of bits in a number that isn't 0.
define function bignum-bits (n :: <bignum>) => (count :: <integer>)
  iterate loop (limb :: <integer> = n.last, count :: <integer> = (n.size - 1) * $limb-bits)
    if (limb == 0) count else loop(ash(limb, -1), count + 1) end
  end
end function;

// Return a negative number, 0 or a positive number if m < n, m = n or m > n.
define function bignum-compare (m :: <bignum>, n :: <bignum>) => (order :: <integer>)
  if (m.size ~== n.size)
    m.size - n.size
  else
    iterate loop (i :: <integer> = m.size - 1)
      if (i < 0)
        0
      else
        let difference :: <integer> = m[i] - n[i];
        if (difference == 0) loop(i - 1) else difference end
      end
    end
  end
end function;

// Set `m` to m - n, which must not be negative.
define function bignum-subtract! (m :: <bignum>, n :: <bignum>) => ()
  let borrow :: <integer> = 0;
  for (i :: <integer> from 0 below m.size)
    let difference :: <integer>
      = m[i] - if (i < n.size) n[i] else 0 end - borrow;
    borrow := if (difference < 0) 1 else 0 end;
    m[i] := logand(difference, $limb-mask);
  end;
  while (~empty?(m) & m.last == 0)
    m.size := m.size - 1;
  end;
end function;


// The parts of the IEEE 754 double-precision format.
define constant $significand-bits :: <integer> = 53; // Including the first, which isn't stored
define constant $minimum-exponent :: <integer> = -1022;
define constant $maximum-exponent :: <integer> = 1023;

define function encode-float
    (negative? :: <boolean>, biased-exponent :: <integer>, significand :: <integer>)
 => (float :: <double-float>)
  let sign = if (negative?) 1 else 0 end;
  let high = logior(ash(sign, 31), ash(biased-exponent, 20),
                    logand(ash(significand, -32), #xFFFFF));
  encode-double-float(as(<machine-word>, logand(significand, #xFFFFFFFF)),
                      as(<machine-word>, high))
end function;

define constant $infinity :: <double-float> = encode-float(#f, #x7FF, 0);
define constant $negative-infinity :: <double-float> = encode-float(#t, #x7FF, 0);
define constant $nan :: <double-float> = encode-float(#f, #x7FF, ash(1, 51));

// Return the number nearest to digits * 10^exponent, or the even one if two are equally near.
// Characters in `digits` that aren't digits are ignored. Returns #f if it's too large.
define function decimal-to-float
    (negative? :: <boolean>, digits :: <byte-string>, exponent :: <integer>)
 => (float :: false-or(<double-float>))
  // The number is m / n.
  let m = make(<bignum>);
  let n = make(<bignum>);
  add!(n, 1);
  let digit-count :: <integer> = 0; // Without leading zeros
  for (char in digits)
    let digit = digit-value(char, 10);
    if (digit)
      bignum-multiply-add!(m, 10, digit);
      if (~empty?(m))
        digit-count := digit-count + 1;
      end;
    end;
  end;
  // The number is less than 10^magnitude, and at least a tenth of that.
  let magnitude = digit-count + exponent;
  if (empty?(m) | magnitude < -330)
    encode-float(negative?, 0, 0)
  elseif (magnitude > 310)
    #f
  else
    let scaled = if (exponent < 0) n else m end;
    for (i :: <integer> from 0 below abs(exponent))
      bignum-multiply-add!(scaled, 10, 0);
    end;
    ratio-to-float(negative?, m, n)
  end
end function;

define function ratio-to-float
    (negative? :: <boolean>, m :: <bignum>, n :: <bignum>)
 => (float :: false-or(<double-float>))
  // Multiply one of them by a power of 2 so that 1 <= m / n < 2. The original number is that times
  // 2^exponent.
  let exponent = bignum-bits(m) - bignum-bits(n);
  bignum-shift-left!(if (exponent < 0) m else n end, abs(exponent));
  if (bignum-compare(m, n) < 0)
    bignum-shift-left!(m, 1);
    exponent := exponent - 1;
  end;
  // Numbers that are too small for the normal format have fewer bits.
  let bit-count = $significand-bits - max(0, $minimum-exponent - exponent);
  if (bit-count < 0)
    encode-float(negative?, 0, 0)
  else
    // Divide, one bit at a time.
    let significand :: <integer> = 0;
    for (i :: <integer> from 0 below bit-count)
      let bit = if (bignum-compare(m, n) >= 0) 1 else 0 end;
      if (bit == 1)
        bignum-subtract!(m, n);
      end;
      significand := significand * 2 + bit;
      bignum-shift-left!(m, 1);
    end;
    // Now m / n is twice the remainder.
    let order = bignum-compare(m, n);
    if (order > 0 | (order == 0 & odd?(significand)))
      significand := significand + 1;
      if (significand == ash(1, $significand-bits))
        significand := ash(significand, -1);
        exponent := exponent + 1;
      end;
    end;
    if (exponent > $maximum-exponent)
      #f
    elseif (significand < ash(1, $significand-bits - 1))
      encode-float(negative?, 0, significand)
    else
      // If rounding made this the smallest normal number then the exponent is one too low.
      encode-float(negative?, max(exponent, $minimum-exponent) + $maximum-exponent, significand)
    end
  end
end function;
