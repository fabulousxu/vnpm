import Vnpm.Api.Protocol
import Vnpm.Config.Workspaces

namespace Vnpm.Api.ArbWorkspaceMap

def rules : Json := .obj [
  ("absent",.str "mapWorkspaces.virtual missing lockfile info"),
  ("invalid",.str "workspaces config expects an Array"),
  ("installed",.str "**/node_modules/**")]

def tokens (raw : List Json) : Except String (List Json) :=
  raw.mapM fun value => do
    let .str pattern := value | throw (if value matches .null then
      "Cannot read properties of null (reading 'match')" else "pattern.match is not a function")
    let (negated, text) := Workspaces.classify pattern
    return .arr [.bool negated,.str text]

/-- A later inclusion can withdraw an earlier exclusion. npm advances
    its index after a deletion, so the next exclusion is retained. -/
def reinclude : List (String × Bool) → List String
  | [] => []
  | (_,true) :: next :: rest => next.1 :: reinclude rest
  | [(_,true)] => []
  | (pattern,false) :: rest => pattern :: reinclude rest

def ordered (rows : List (List String)) (ignored : List String) : List String :=
  let blocked := Std.HashSet.ofList ignored
  rows.flatten.filter (!blocked.contains ·)

def flag : Json → Option (String × Bool)
  | .arr [.str pattern,.bool matched] => some (pattern,matched)
  | _ => none

def group : Json → Option (List String)
  | .arr items => items.mapM Json.string?
  | _ => none

def strings (xs : List String) := Json.arr (xs.map Json.str)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "patterns",.arr values] =>
    match tokens values with
    | .error message => .ok (.arr [.bool false,.str message])
    | .ok rows => .ok (.arr [.bool true,.arr rows])
  | .arr [.str "include",.arr values] => do
    let some entries := values.mapM flag | throw invalid
    return strings (reinclude entries)
  | .arr [.str "order",.arr rows,.arr skipped] => do
    let some hits := rows.mapM group | throw invalid
    let some negatives := skipped.mapM Json.string? | throw invalid
    return strings (ordered hits negatives)
  | _ => .error invalid

end Vnpm.Api.ArbWorkspaceMap
