import Vnpm.Archive.GitEncoding

namespace Vnpm.Archive.GitUcs4

open GitModules

/-- Git's glibc UCS-4 conversion accepts the historical one- to six-byte
    input forms. These values never become Lean Char or UTF-32 input. -/
def order (name : String) : Option Bool :=
  match name.toUpper with
  | "UCS-4" | "UCS4" | "UCS-4BE" | "CSUCS4" | "ISO-10646" | "ISO-10646/UCS4"
  | "10646-1:1993" | "10646-1:1993/UCS4" => some true
  | "UCS-4LE" => some false
  | _ => none

structure Pending where
  left : Nat
  minimum : Nat
  value : Nat
  deriving BEq, Repr

def start : Pending := ⟨0,0,0⟩

inductive Step where
  | more (p : Pending)
  | done (n : Nat)
  deriving BEq, Repr

def lead (b : UInt8) : Option Step :=
  let n := b.toNat
  if n < 128 then some (.done n)
  else if n < 194 then none
  else if n < 224 then some (.more ⟨1,128,n - 192⟩)
  else if n < 240 then some (.more ⟨2,2048,n - 224⟩)
  else if n < 248 then some (.more ⟨3,65536,n - 240⟩)
  else if n < 252 then some (.more ⟨4,0x200000,n - 248⟩)
  else if n < 254 then some (.more ⟨5,0x4000000,n - 252⟩)
  else none

def read (p : Pending) (b : UInt8) : Option Step :=
  if p.left == 0 then lead b
  else if b.toNat < 128 || b.toNat ≥ 192 then none
  else
    let n := p.value * 64 + (b.toNat - 128)
    if p.left > 1 then some (.more ⟨p.left - 1,p.minimum,n⟩)
    else if n < p.minimum || n ≥ 0x80000000 || (0xd800 ≤ n && n < 0xe000) then none
    else some (.done n)

@[inline]
def step {α : Type} (emit : α → Nat → α) (state : Option (Pending × α)) (b : UInt8) :
    Option (Pending × α) := do
  let (p,out) ← state
  match ← read p b with
  | .more q => return (q,out)
  | .done n => return (start,emit out n)

@[inline]
def finish {α : Type} (state : Option (Pending × α)) : Option α := do
  let (p,out) ← state
  guard (p.left == 0)
  return out

@[inline]
def scan {α : Type} (emit : α → Nat → α) (initial : α) (raw : ByteArray) : Option α :=
  finish (raw.data.foldl (step emit) (some (start,initial)))

def count (bytes _ : Nat) : Nat := bytes + 4

def size (raw : ByteArray) : Option Nat := scan count 0 raw

def write (big : Bool) (raw : ByteArray) : Option ByteArray :=
  scan (GitEncoding.unit32 big) .empty raw

def convert (big : Bool) (raw : ByteArray) (left : Balance) : Option (ByteArray × Balance) := do
  let some n := size raw | return (raw,left)
  let next ← left.reserve (n - raw.size) 0
  return (← write big raw,next)

end Vnpm.Archive.GitUcs4
