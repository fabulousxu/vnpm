import Vnpm.Api.Protocol

namespace Vnpm.Api.Wire

/-- Two big-endian uint32 lengths, a regular JSON protocol envelope, and a
    binary tail. A single child reads exactly one request and emits one reply. -/
structure Sizes where
  json : Nat
  body : Nat
  deriving Repr, BEq

def word (n : Nat) : List UInt8 :=
  [(n/16777216).toUInt8, (n/65536).toUInt8, (n/256).toUInt8, n.toUInt8]

def nat (a b c d : UInt8) : Nat :=
  a.toNat * 16777216 + b.toNat * 65536 + c.toNat * 256 + d.toNat

def header (sizes : Sizes) : List UInt8 := word sizes.json ++ word sizes.body

def parse : List UInt8 → Except Error Sizes
  | [a,b,c,d,e,f,g,h] => .ok ⟨nat a b c d, nat e f g h⟩
  | _ => .error invalid

def bounded (maxBody : Nat) (s : Sizes) : Except Error Sizes :=
  if s.json > limit || s.body > maxBody then .error tooLarge else .ok s

def check (s : Sizes) (raw body endBytes : ByteArray) : Except Error (String × Json) :=
  if raw.size == s.json && body.size == s.body && endBytes.size == 0 then decode raw
  else .error invalid

structure Packet where
  metadata : Json
  body : ByteArray := .empty

abbrev Reply := Except Error Packet

structure Parts where
  metadata : ByteArray
  body : ByteArray := .empty

def failure (e : Error) : Parts := ⟨encode (.error e),.empty⟩

def outgoing (maxBody : Nat) : Reply → Parts
  | .error e => failure e
  | .ok p =>
    let raw := (answer (.ok p.metadata)).render.toUTF8
    match bounded maxBody ⟨raw.size,p.body.size⟩ with
    | .error e => failure e
    | .ok _ => ⟨raw,p.body⟩

end Vnpm.Api.Wire
