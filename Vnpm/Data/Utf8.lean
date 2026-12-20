namespace Vnpm.Utf8

/-- Decode like Buffer.toString('utf8'), replacing each maximal ill-formed
    subpart separately. In particular, a bad continuation is reconsidered
    as the first byte of the next sequence. -/
def decode (bytes : ByteArray) : String := Id.run do
  if let some text := String.fromUTF8? bytes then return text
  let mut output := ""
  let mut remaining := 0
  let mut scalar := 0
  let mut low := 128
  let mut high := 191
  for byte in bytes.data do
    let b := byte.toNat
    if remaining > 0 then
      let accepted := low ≤ b && b ≤ high
      low := 128
      high := 191
      if accepted then
        scalar := scalar * 64 + (b - 128)
        remaining := remaining - 1
        if remaining == 0 then output := output.push (Char.ofNat scalar)
        continue
      output := output.push '�'
      remaining := 0
    if b < 128 then output := output.push (Char.ofNat b)
    else if b < 194 || b > 244 then output := output.push '�'
    else if b < 224 then
      scalar := b - 192
      remaining := 1
    else if b < 240 then
      scalar := b - 224
      remaining := 2
      if b == 224 then low := 160
      if b == 237 then high := 159
    else
      scalar := b - 240
      remaining := 3
      if b == 240 then low := 144
      if b == 244 then high := 143
  return if remaining == 0 then output else output.push '�'

end Vnpm.Utf8
