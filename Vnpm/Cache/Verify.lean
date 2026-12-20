import Vnpm.Cache.Index

namespace Vnpm.Cache

inductive Disposition where
  | keep
  | corrupt
  | orphan
  deriving Repr, DecidableEq

def classify (marked : Bool) (expected measured : String) : Disposition :=
  if !marked then .orphan else if expected == measured then .keep else .corrupt

structure Stats where
  verified : Nat := 0
  kept : Nat := 0
  reclaimed : Nat := 0
  removed : Nat := 0
  corrupt : Nat := 0
  missing : Nat := 0
  entries : Nat := 0
  deriving Repr, BEq

def Stats.add (s : Stats) (decision : Disposition) (size : Nat) : Stats :=
  match decision with
  | .keep => {s with verified := s.verified + 1, kept := s.kept + size}
  | .orphan | .corrupt =>
    {s with
      reclaimed := s.reclaimed + 1
      removed := s.removed + size
      corrupt := s.corrupt + (if decision == .corrupt then 1 else 0)}

def Stats.record (s : Stats) (present : Bool) : Stats :=
  if present then {s with entries := s.entries + 1} else {s with missing := s.missing + 1}

def seconds (ms : Nat) : String :=
  let frac := (((toString (1000 + ms % 1000)).drop 1).dropEndWhile (· == '0')).toString
  toString (ms / 1000) ++ (if frac.isEmpty then "" else "." ++ frac)

def Stats.report (s : Stats) (path : String) (ms : Nat) : String := Id.run do
  let mut lines := [s!"Cache verified and compressed ({path})",
    s!"Content verified: {s.verified} ({s.kept} bytes)"]
  if s.corrupt != 0 then lines := lines ++ [s!"Corrupted content removed: {s.corrupt}"]
  if s.reclaimed != 0 then
    lines := lines ++ [s!"Content garbage-collected: {s.reclaimed} ({s.removed} bytes)"]
  if s.missing != 0 then lines := lines ++ [s!"Missing content: {s.missing}"]
  return String.intercalate "\n" (lines ++ [s!"Index entries: {s.entries}", s!"Finished in {seconds ms}s"])

end Vnpm.Cache
