import Vnpm.Integrity.Check
import Vnpm.Data.Inspect

namespace Vnpm.Arborist.IntegrityError

open Inspect Integrity

def options (h : Integrity.Hash) :=
  (h.options.splitOn "?").drop 1

def hashObject (h : Integrity.Hash) (level : Nat) (color : Bool) : Piece :=
  let fields := [("source", Json.str h.render), ("digest", .str h.digest),
    ("algorithm", .str h.alg.label), ("options", .arr ((options h).map Json.str))]
  let rows := fields.map fun (k, v) => property color k (render color (level+1) v 3)
  collection rows level false false "Hash "

def hashes (hs : List Integrity.Hash) (level : Nat) (color brief : Bool) :=
  let items := hs.map fun h =>
    if brief then piece "[Hash]" "36" color else hashObject h (level+1) color
  collection items level true false

def matching (hs : List Integrity.Hash) (alg : Algorithm) :=
  hs.filter fun h => h.alg == alg

def group (hs : List Integrity.Hash) (color brief : Bool) : Piece :=
  let keys := (hs.map (·.alg)).eraseDups
  let items := keys.map fun alg =>
    property color alg.label (hashes (matching hs alg) 2 color brief)
  collection items 1 false false "Integrity "

/-- proc-log inspects deeply. The second diagnostic goes through
    console.error, whose default depth stops before nested Hash objects. -/
def rows (expected : String) (found : Integrity.Hash) (color brief : Bool) : List String :=
  let hs := parse expected
  ["  found: " ++ (group [found] color brief).text,
   "  expected: " ++ (hashes (matching hs found.alg) 1 color false).text,
   "  algorithm: " ++ value (some (.str found.alg.label)) color,
   "  sri: " ++ (group hs color brief).text]

end Vnpm.Arborist.IntegrityError
