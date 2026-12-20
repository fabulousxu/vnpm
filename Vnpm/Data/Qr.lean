import Vnpm.Data.Utf16

/-!
The byte mode and low error-correction level used by npm's qrcode-terminal.
The input is the low byte of each JavaScript code unit, including both halves
of a surrogate pair. This intentionally differs from UTF-8 QR encoders.
-/
namespace Vnpm.Qr

structure Spec where
  version : Nat
  blocks : Nat
  parity : Nat
  deriving Repr, BEq

/-- Level L block count and parity bytes per block, for versions 1 to 40. -/
def layouts : List (Nat × Nat) := [
  (1,7),(1,10),(1,15),(1,20),(1,26),(2,18),(2,20),(2,24),(2,30),(4,18),
  (4,20),(4,24),(4,26),(4,30),(6,22),(6,24),(6,28),(6,30),(7,28),(8,28),
  (8,28),(9,28),(9,30),(10,30),(12,26),(12,28),(12,30),(13,30),(14,30),(15,30),
  (16,30),(17,30),(18,30),(19,30),(19,30),(20,30),(21,30),(22,30),(24,30),(25,30)]

def specs := layouts.zipIdx.map fun ((b,e),i) => Spec.mk (i+1) b e

def Spec.side (q : Spec) := 4 * q.version + 17

def Spec.axes (q : Spec) := q.version / 7 + 2

/-- All modules other than fixed patterns, format and version information. -/
def Spec.slots (q : Spec) :=
  let v := q.version
  let a := q.axes
  (16 * v + 128) * v + 64 - (if v < 2 then 0 else (25 * a - 10) * a - 55)
    - (if v < 7 then 0 else 36)

def Spec.capacity (q : Spec) := q.slots / 8 - q.blocks * q.parity

def Spec.overhead (q : Spec) := if q.version < 10 then 2 else 3

def select (length : Nat) := specs.find? fun q => length + q.overhead ≤ q.capacity

def bytes (s : String) := (Utf16.units s).map Nat.toUInt8

/-- The 4-bit byte mode tag and 8- or 16-bit length leave a half byte.
    Finish the final half byte with the four zero terminator bits. -/
def shifted (carry : UInt8) : List UInt8 → List UInt8
  | [] => [carry <<< 4]
  | b::bs => ((carry <<< 4) ||| (b >>> 4)) :: shifted b bs

def frame (q : Spec) (input : List UInt8) : List UInt8 :=
  let n := input.length
  let tag := if q.version < 10 then [(0x40 : UInt8) ||| (n >>> 4).toUInt8]
    else [(0x40 : UInt8) ||| (n >>> 12).toUInt8, (n >>> 4).toUInt8]
  tag ++ shifted n.toUInt8 input

def padded (q : Spec) (input : List UInt8) : List UInt8 :=
  let raw := frame q input
  raw ++ (List.range (q.capacity - raw.length)).map fun i => if i % 2 == 0 then 0xec else 0x11

/-- Multiplication in the QR code's byte alphabet modulo x⁸+x⁴+x³+x²+1. -/
private def mul (a b : UInt8) : UInt8 := Id.run do
  let mut x := a
  let mut y := b
  let mut z := 0
  for _ in [:8] do
    if y &&& 1 == 1 then z := z ^^^ x
    x := (x <<< 1) ^^^ (if x &&& 0x80 == 0 then 0 else 0x1d)
    y := y >>> 1
  return z

/-- Coefficients after the leading 1, in descending degree order. -/
private def generator (degree : Nat) : Array UInt8 := Id.run do
  let mut g := #[1]
  let mut root := 1
  for i in [:degree] do
    g := g.push 0
    for j in [:i+1] do
      let k := i-j
      let v := g[k+1]! ^^^ mul root g[k]!
      g := g.set! (k+1) v
    root := mul root 2
  return g.extract 1

private def parity (g data : Array UInt8) : Array UInt8 := Id.run do
  let mut r := Array.replicate g.size 0
  for b in data do
    let factor := b ^^^ r[0]?.getD 0
    for i in [:g.size] do
      let v := (r[i+1]?.getD 0) ^^^ mul factor g[i]!
      r := r.set! i v
  return r

def Spec.portion (q : Spec) (i : Nat) :=
  q.capacity / q.blocks + if i < q.blocks - q.capacity % q.blocks then 0 else 1

private def weave (blocks : Array (Array UInt8)) (width : Nat) (out : Array UInt8) :=
  Id.run do
    let mut a := out
    for i in [:width] do
      for block in blocks do
        if let some b := block[i]? then a := a.push b
    return a

def codewords (q : Spec) (input : List UInt8) : Array UInt8 := Id.run do
  let data := (padded q input).toArray
  let g := generator q.parity
  let mut offset := 0
  let mut blocks := #[]
  let mut checks := #[]
  for i in [:q.blocks] do
    let endPos := offset + q.portion i
    let block := data.extract offset endPos
    blocks := blocks.push block
    checks := checks.push (parity g block)
    offset := endPos
  return weave checks q.parity (weave blocks (q.capacity / q.blocks + 1) #[])

end Vnpm.Qr
