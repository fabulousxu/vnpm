import Vnpm.Archive.GitModules

namespace Vnpm.Archive.GitIdent

open GitModules

def marker (oid : Package.GitSource.Id) : ByteArray :=
  ("$Id: " ++ oid.text ++ " $").toUTF8

inductive Cursor where
  | plain | dollar | first | name
  | payload (size : Nat) (padded lastBlank foreignName : Bool)
  deriving Repr, DecidableEq

inductive Step where
  | more (cursor : Cursor)
  | replace (length : Nat)
  deriving Repr, DecidableEq

def blank (b : UInt8) : Bool := b == 32 || b == 9 || b == 13

/-- Git's streaming reader consumes the byte at a mismatch. The
    buffered reader can start again at that dollar sign and tests for
    interior spaces even when the long spelling has no leading space. -/
def advance (buffered : Bool) (cursor : Cursor) (b : UInt8) : Step :=
  let restart := if buffered && b == 36 then Cursor.dollar else .plain
  match cursor with
  | .plain => .more (if b == 36 then .dollar else .plain)
  | .dollar => .more (if b == 73 then .first else restart)
  | .first => .more (if b == 100 then .name else restart)
  | .name =>
    if b == 36 then .replace 4
    else .more (if b == 58 then .payload 0 false false false else .plain)
  | .payload n padded prev foreignName =>
    if b == 10 then .more .plain
    else if b == 36 then
      if foreignName then .more restart else .replace (n+5)
    else if n == 0 then .more (.payload 1 (buffered || b == 32) false false)
    else .more (.payload (n+1) padded (if buffered then b == 32 else blank b) (foreignName || (padded && prev)))

structure State where
  cursor : Cursor := .plain
  pos : Nat := 0
  copied : Nat := 0
  out : ByteArray := ByteArray.empty

/-- Delay copying bytes until a complete keyword has been recognized.
    An unfinished keyword is part of the untouched suffix. -/
def push (buffered : Bool) (raw replacement : ByteArray) (limit : Nat) (state : State) (b : UInt8) : Option State :=
  let pos := state.pos + 1
  match advance buffered state.cursor b with
  | .more cursor => some {state with cursor,pos}
  | .replace length =>
    let start := pos - length
    if length > pos || state.copied > start || pos > raw.size ||
        state.out.size + (start - state.copied) + replacement.size > limit then none
    else
      let out := state.out ++ raw.extract state.copied start ++ replacement
      some {pos, copied := pos, out}

def finish (raw : ByteArray) (limit : Nat) (s : State) : Option ByteArray := do
  guard (s.pos == raw.size && s.copied ≤ raw.size && s.out.size + (raw.size - s.copied) ≤ limit)
  return s.out ++ raw.extract s.copied raw.size

def expand (buffered : Bool) (oid : Package.GitSource.Id) (raw : ByteArray) (limit : Nat) : Option ByteArray := do
  let state ← raw.data.foldlM (push buffered raw (marker oid) limit) {}
  finish raw limit state

def convert (enabled buffered : Bool) (oid : Package.GitSource.Id) (raw : ByteArray) (left : Balance) :
    Option (ByteArray × Balance) := do
  if !enabled then return (raw,left)
  let out ← expand buffered oid raw (raw.size + left.bytes)
  let next ← left.reserve (out.size - raw.size) 0
  return (out,next)

end Vnpm.Archive.GitIdent
