import Vnpm.SemVer.Relations

namespace Vnpm.Audit.Ranges

open SemVer

def parse (raw : String) := Range.parse raw true true

def matchesVersion (r : Option Range) (v : String) := r.any (·.satisfies v)

def order (raw : List String) : List String :=
  let parsed := raw.map fun s => (s,(SemVer.parse s true).getD default)
  (parsed.mergeSort (fun a b => (cmpBuild a.2 b.2).isLE)).map Prod.fst

structure Segment where
  start : String
  stop : String
  deriving Repr, Inhabited

def Segment.compact (first last : String) (s : Segment) :=
  if s.stop == last then if s.start == first then "*" else ">=" ++ s.start
  else if s.start == s.stop then s.start
  else if s.start == first then "<=" ++ s.stop
  else s.start ++ " - " ++ s.stop

def Segment.explicit (last : String) (s : Segment) :=
  if s.stop == last then ">=" ++ s.start
  else if s.start == s.stop then s.start
  else s.start ++ " - " ++ s.stop

/-- A miss closes a run. For calculated advisories npm lets skipped prereleases
    bridge two hits, even at the beginning of the run. -/
def runs (versions : List String) (hit : String → Bool) (bridge : Bool) : List Segment := Id.run do
  let mut spans := #[]
  let mut start := none
  let mut stop := none
  for v in versions do
    if hit v then
      start := some (start.getD v)
      stop := some v
    else if bridge && v.contains '-' then
      start := some (start.getD v)
    else
      if let some e := stop then spans := spans.push (Segment.mk (start.getD e) e)
      start := none
      stop := none
  if let some e := stop then spans := spans.push (Segment.mk (start.getD e) e)
  return spans.toList

def shorter (raw compact : String) :=
  if Utf16.length compact < Utf16.length raw then compact else raw

/-- Summarize only against the supplied releases, already ordered by semver.
    Other or future versions need not have the same membership. -/
def simplify (versions : List String) (raw : String) :=
  let spans := runs versions (matchesVersion (parse raw)) false
  let compact := spans.map (Segment.compact (versions.headD "") (versions.getLast?.getD ""))
  shorter raw (String.intercalate " || " compact)

def calculate (versions affected : List String) := Id.run do
  -- Noncanonical keys are kept in the original version list, while the
  -- calculator records normalized names. Use the same ordered cursor.
  let mut rest := affected
  let mut hits : Std.HashSet String := {}
  for v in versions do
    if rest.head? == some v then
      hits := hits.insert v
      rest := rest.drop 1
  let spans := runs versions hits.contains true
  if spans.isEmpty then return "<0.0.0-0"
  let full := spans.map (Segment.explicit (versions.getLast?.getD ""))
  return simplify versions (String.intercalate " || " full)

end Vnpm.Audit.Ranges
