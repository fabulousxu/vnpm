namespace Vnpm.Binary

def digit (n : Nat) : Char :=
  Char.ofNat (if n < 10 then n + 48 else n + 87)

def hexByte (b : UInt8) : String :=
  String.ofList [digit (b.toNat / 16), digit (b.toNat % 16)]

def hex (data : ByteArray) : String :=
  data.data.foldl (fun result b => result ++ hexByte b) ""

def sextet (c : Char) : Option Nat :=
  if c >= 'A' && c <= 'Z' then some (c.toNat - 65)
  else if c >= 'a' && c <= 'z' then some (c.toNat - 71)
  else if c >= '0' && c <= '9' then some (c.toNat + 4)
  else if c == '+' || c == '-' then some 62
  else if c == '/' || c == '_' then some 63
  else none

/-- Each four Base64 characters encode exactly one 24-bit integer.
    Read only the cells visited during a lookup. -/
def cell24 (data : ByteArray) (i : Nat) : Nat :=
  let digit := fun j => (sextet (Char.ofNat (data[4*i+j]?.getD 0).toNat)).getD 0
  digit 0 * 262144 + digit 1 * 4096 + digit 2 * 64 + digit 3

/-- Match Buffer.from(text, "base64") for display of existing integrity
    metadata. This deliberately tolerant decoder is not a verifier. -/
def displayBase64 (s : String) : ByteArray := Id.run do
  let mut bytes := ByteArray.empty
  let mut left := 0
  let mut bits := 0
  for c in s.toList do
    if c == '=' then break
    let some n := sextet c | continue
    left := left * 64 + n
    bits := bits + 6
    if bits ≥ 8 then
      bits := bits - 8
      let k := 2 ^ bits
      bytes := bytes.push (left / k).toUInt8
      left := left % k
  return bytes

end Vnpm.Binary
