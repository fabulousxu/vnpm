import Vnpm.Api.Protocol
import Vnpm.Exec.Command

namespace Vnpm.Api.ExecLookup

open Config Exec

/-- The JS boundary assigns one identifier to each SameValueZero class.
    Strings, object references and even non-JSON values need no coercion.
    Only own enumerable bin names are eligible. -/
abbrev Bin := String × (String × Bool)

def read : Json → Except Error Bin
  | .arr [.str key,.str id,.bool active] => .ok (key,id,active)
  | _ => .error invalid

def select (xs : List Bin) (name : Option String) := selectBin xs name Prod.snd

def choose : Json → Result
  | .arr [.arr rows,raw] => do
    let name ← match raw with
      | .null => pure none
      | .str s => pure (some s)
      | _ => throw invalid
    return ((select (← rows.mapM read) name).map Json.str).getD .null
  | _ => .error invalid

/-- A match at the root itself is included. A missing boundary allows
    the entire lexical ancestor chain. The JS caller supplies Unicode
    lower-case paths separately to preserve original path spellings. -/
def count (folded root : String) :=
  ((Path.ancestors folded).takeWhile (· != root)).length + 1

def probes (start name folded : String) (root : Option String) : List BinProbe :=
  let n := (root.map (count folded)).getD 1
  (localBins start name).take n

def encode (probe : BinProbe) : Json := .arr [.str probe.directory,.str probe.file]

def paths : Json → Result
  | .arr [.str start,.str name,.str folded,raw] => do
    let root ← match raw with
      | .null => pure none
      | .str path => pure (some path)
      | _ => throw invalid
    if !start.startsWith '/' || !folded.startsWith '/' || root.any (!·.startsWith '/') ||
        (Path.components start).length != (Path.components folded).length then throw invalid
    return .arr ((probes start name folded root).map encode)
  | _ => .error invalid

end Vnpm.Api.ExecLookup
