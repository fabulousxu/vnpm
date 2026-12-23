import Vnpm.Api.ArbDecision
import Vnpm.Api.ExecPolicy

namespace Vnpm.Api.ArbReview
open ArbDecision Lifecycle

def stop := anyOf [["ignored","omit"],["bypass"],["missing"]]
def exclude := anyOf [["root"],["workspace"],["link"],["bundled"],["inert"],
  ["skip","extraneous","parentless","unlinked"]]

def rules : Json := .obj [
  ("stop",stop.encode id Json.bool), ("exclude",exclude.encode id Json.bool),
  ("code",.str "ESTRICTALLOWSCRIPTS")]

def event : Json → Option (String × Json)
  | .arr [.str key,.str body] => some (key,.str body)
  | _ => none

def line (name suffix : String) (events : Json.Fields) : String :=
  "  " ++ name ++ suffix ++ " (" ++ Review.describe events ++ ")"

def render : Json → Option String
  | .null => some "" -- A hole in a sparse JS array contributes an empty line.
  | .arr [.str name,.str suffix,.arr rows] => do
    let events ← rows.mapM event
    return line name suffix events
  | _ => none

/-- The library reports an empty list with a blank detail line. CLI
    callers generally avoid constructing an error when there are no rows. -/
def message (count : String) (lines : List String) (help : String) : String :=
  CLI.BuildLog.strictTextWithCount count lines (if lines.isEmpty then "\n" ++ help else help)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str count,.arr rows,.str help] => do
    let some lines := rows.mapM render | throw invalid
    return .str (message count lines help)
  | _ => .error invalid

end Vnpm.Api.ArbReview
