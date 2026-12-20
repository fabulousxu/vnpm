import Vnpm.Data.Binary

namespace Vnpm.Binary

def alphabet := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".toList.toArray

def base64 (data : ByteArray) : String := Id.run do
  let mut result := ""
  let mut bits := 0
  let mut active := 0
  for b in data.data do
    bits := bits + 8
    active := active * 256 + b.toNat
    for _ in [:2] do
      if bits < 6 then break
      bits := bits - 6
      let k := 2 ^ bits
      result := result.push (alphabet[active / k]?.getD '=')
      active := active % k
  if bits > 0 then
    result := result.push (alphabet[active * 2 ^ (6 - bits)]?.getD '=')
    result := result ++ if bits == 2 then "==" else "="
  return result

def decode64 (s : String) : Option ByteArray := do
  let data := displayBase64 s
  guard (base64 data == s)
  return data

def unhex (s : String) : Option ByteArray := do
  guard (s.length % 2 == 0)
  let mut result := ByteArray.empty
  let mut high := none
  for c in s.toLower.toList do
    let digit ← if c.isDigit then some (c.toNat - 48)
      else if c >= 'a' && c <= 'f' then some (c.toNat - 87) else none
    match high with
    | some h =>
      result := result.push (16 * h + digit).toUInt8
      high := none
    | none => high := some digit
  return result

end Vnpm.Binary
