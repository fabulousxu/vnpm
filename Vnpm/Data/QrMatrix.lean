import Vnpm.Data.Qr

namespace Vnpm.Qr

/-- The three corners have the long finder pattern instead of alignment marks. -/
def Spec.centres (q : Spec) : List Nat :=
  if q.version < 2 then [] else
  let n := q.axes
  let step := if q.version == 32 then 26 else (4 * q.version + 2 * n + 1) / (2 * n - 2) * 2
  6 :: ((List.range (n-1)).reverse.map fun i => q.side - 7 - i * step)

private def distance (x y : Nat) := x - y + (y - x)

/-- 2 marks a module not yet assigned. -/
private def fixed (q : Spec) : ByteArray := Id.run do
  let n := q.side
  let mut a := ByteArray.mk (Array.replicate (n*n) 2)
  for (r,c) in [(0,0),(n-8,0),(0,n-8)] do
    let y := if r == 0 then 3 else 4
    let x := if c == 0 then 3 else 4
    for i in [:8] do
      for j in [:8] do
        let d := max (distance i y) (distance j x)
        a := a.set! ((r+i)*n+c+j) (d == 3 || d ≤ 1).toUInt8
  let centres := q.centres
  for r in centres do
    for c in centres do
      if a[r*n+c]! != 2 then continue
      for i in [:5] do
        for j in [:5] do
          let d := max (distance 2 i) (distance 2 j)
          a := a.set! ((r-2+i)*n+(c-2+j)) (d != 1).toUInt8
  for i in [8:n-8] do
    let v := (i % 2 == 0).toUInt8
    if a[6*n+i]! == 2 then a := a.set! (6*n+i) v
    if a[i*n+6]! == 2 then a := a.set! (i*n+6) v
  return a

private def bch (data degree width generator : Nat) : Nat := Id.run do
  let bits := data <<< degree
  let mut rest := bits
  for i in [:width] do
    let atBit := width - 1 - i
    if rest.testBit (degree + atBit) then rest := rest ^^^ (generator <<< atBit)
  return bits ||| rest

def formatBits (mask : Nat) : Nat := bch (8 + mask) 10 5 0x537 ^^^ 0x5412

def versionBits (version : Nat) : Nat := bch version 12 6 0x1f25

/-- The original mask search treats all metadata, including the dark module,
    as white. Fill both copies only once the mask has been chosen. -/
private def metadata (q : Spec) (grid : ByteArray) (mask : Option Nat) : ByteArray := Id.run do
  let n := q.side
  let fmt := (mask.map formatBits).getD 0
  let mut a := grid
  for i in [:15] do
    let r := if i < 6 then i else if i < 8 then i+1 else n-15+i
    let c := if i < 8 then n-1-i else if i == 8 then 7 else 14-i
    let bit := (fmt.testBit i).toUInt8
    a := a.set! (r*n+8) bit
    a := a.set! (8*n+c) bit
  a := a.set! ((n-8)*n+8) mask.isSome.toUInt8
  if q.version ≥ 7 then
    let bits := if mask.isSome then versionBits q.version else 0
    for i in [:18] do
      let r := i/3
      let c := n-11+i%3
      let bit := (bits.testBit i).toUInt8
      a := a.set! (r*n+c) bit
      a := a.set! (c*n+r) bit
  return a

def template (q : Spec) := metadata q (fixed q) none

/-- Start at the bottom right, traverse two columns at once, skipping the
    entire timing column. Odd pairs go down, even pairs go up. -/
def path (q : Spec) (grid : ByteArray) : Array Nat := Id.run do
  let n := q.side
  let mut out := Array.emptyWithCapacity q.slots
  for pair in [:n/2] do
    let right := n-1-2*pair
    let col := if right ≤ 6 then right-1 else right
    for i in [:n] do
      let r := if pair % 2 == 0 then n-1-i else i
      for j in [:2] do
        let k := r*n+col-j
        if grid[k]! == 2 then out := out.push k
  return out

def masked (mask r c : Nat) : Bool :=
  match mask with
  | 0 => (r+c) % 2 == 0
  | 1 => r % 2 == 0
  | 2 => c % 3 == 0
  | 3 => (r+c) % 3 == 0
  | 4 => (r/2+c/3) % 2 == 0
  | 5 => r*c%2 + r*c%3 == 0
  | 6 => (r*c%2 + r*c%3) % 2 == 0
  | _ => (r*c%3 + (r+c)%2) % 2 == 0

def payloadBit (data : Array UInt8) (i : Nat) : Bool :=
  (data[i/8]?.getD 0).toNat.testBit (7 - i%8)

def applyMask (q : Spec) (grid : ByteArray) (route : Array Nat) (data : Array UInt8)
    (mask : Nat) : ByteArray := Id.run do
  let mut a := grid
  let n := q.side
  for i in [:route.size] do
    let k := route[i]!
    let v := payloadBit data i != masked mask (k/n) (k%n)
    a := a.set! k v.toUInt8
  return a

@[inline] private def pattern (a : ByteArray) (k d : Nat) : Bool :=
  a[k+d]! == 0 && a[k+2*d]! == 1 && a[k+3*d]! == 1 && a[k+4*d]! == 1 &&
  a[k+5*d]! == 0 && a[k+6*d]! == 1

/-- qrcode-terminal scores all eight neighbors, each solid square and
    each 1011101. Multiply by area to keep the balance term exact. -/
def penalty (n : Nat) (a : ByteArray) : Nat := Id.run do
  let mut score := 0
  let mut dark := 0
  for r in [:n] do
    for c in [:n] do
      let k := r*n+c
      let b := a[k]!
      let mut same := 0
      for i in [r-1:min n (r+2)] do
        for j in [c-1:min n (c+2)] do
          if b == a[i*n+j]! then same := same+1
      if same > 6 then score := score + (same-3)
      if c+1 < n && r+1 < n && b == a[k+1]! && b == a[k+n]! && b == a[k+n+1]! then
        score := score + 3
      if b == 1 then
        dark := dark+1
        if c+6 < n && pattern a k 1 then score := score + 40
        if r+6 < n && pattern a k n then score := score + 40
  return score * (n*n) + 100 * distance (2*dark) (n*n)

def best (score : Nat → Nat) : Nat → Nat × Nat
  | 0 => (0,score 0)
  | i+1 =>
    let prev := best score i
    let next := score (i+1)
    if next < prev.2 then (i+1,next) else prev

structure Symbol where
  side : Nat
  mask : Nat
  grid : ByteArray

def encode (q : Spec) (data : Array UInt8) : Symbol :=
  let grid := template q
  let route := path q grid
  let paint := applyMask q grid route data
  let mask := (best (penalty q.side ∘ paint) 7).1
  ⟨q.side,mask,metadata q (paint mask) (some mask)⟩

def make (text : String) : Except String Symbol := do
  let input := bytes text
  let some q := select input.length
    | throw s!"code length overflow. ({input.length * 8 + 20}>23648)"
  return encode q (codewords q input)

end Vnpm.Qr
