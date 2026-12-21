namespace Vnpm.JS

/-- ECMAScript WhiteSpace and LineTerminator code points used by String.trim. -/
def whitespace (c : Char) : Bool :=
  let n := c.toNat
  (9 ≤ n && n ≤ 13) || (0x2000 ≤ n && n ≤ 0x200a) ||
    [32, 160, 0x1680, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff].contains n

def trim (text : String) : String :=
  ((text.dropWhile whitespace).dropEndWhile whitespace).toString

end Vnpm.JS
