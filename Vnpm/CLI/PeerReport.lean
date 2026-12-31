import Vnpm.Graph.PeerReport
import Vnpm.CLI.Explain
import Vnpm.CLI.Diagnostics

namespace Vnpm.CLI.PeerReport

open Vnpm.Graph.PeerReport

/-- Live conflicts can already contain a summary prepared when the graph
    was captured. For full explanation objects apply the same width rule. -/
def visibleRows (n : Json) (depth : Nat) : List Json × String :=
  let edges := (n.get "dependents").items
  let count := limit depth
  let overflow := edges.drop count
  let more := if overflow.isEmpty then n.text "more"
    else summaryNames (overflow.map fun edge => (edge.get "from").text "name" "the root project")
  (edges.take count, more)

def nodeText (color : Bool) (n : Json) (depth : Nat) (seen : List String := []) : String :=
  Explain.renderWith (m := Id) color visibleRows (Explain.heading · color) n seen depth

def edgeText (row : Json) (color : Bool) (depth : Nat) : String :=
  Explain.renderEdge (m := Id) row color [] (fun n seen => nodeText color n (depth - 1) seen)

def explain (r : Report) (color : Bool) (depth : Nat) : String :=
  let relation := fun e => edgeText e color depth
  let found := match r.current with
    | some n => nodeText color n depth
    | none => relation (r.currentEdge.getD r.edge)
  let conflict := r.peer.map fun n => "\n\nConflicting peer dependency: " ++ nodeText color n depth
  let context := if r.owner == .null then "" else "While resolving: " ++ Explain.heading r.owner color ++ "\n"
  context ++ "Found: " ++ found ++
    "\n\nCould not resolve dependency:\n" ++ relation r.edge ++ conflict.getD ""

def warningHeader (cfg : Config.Layers) (message : String) : String :=
  let title := paint cfg.logColor "94" "39" "ERESOLVE"
  logLines cfg "warn" (title ++ " " ++ message)

/-- ERESOLVE has two log calls. The renderer receives the original report
    and the stderr color policy, with an independent two-level budget. -/
def warningWith {α : Type} (cfg : Config.Layers) (message : String) (report : α)
    (render : α → Bool → Nat → String) : String :=
  warningHeader cfg message ++ logLines cfg "warn" (Config.redact (render report cfg.logColor 2))

def warning (cfg : Config.Layers) (r : Report) : String :=
  -- display.js writes the heading first. With a bare nested node there
  -- is no peerConflict.peer for explain-eresolve.js to display at warn.
  if r.nestedCurrent.isSome then warningHeader cfg "overriding peer dependency"
  else warningWith cfg "overriding peer dependency" r explain

def advice (strict : Bool) : String :=
  let flags := if strict then "--no-strict-peer-deps, --force, or --legacy-peer-deps"
    else "--force or --legacy-peer-deps"
  "Fix the upstream dependency conflict, or retry this command with " ++ flags ++
    " to accept an incorrect (and potentially broken) dependency resolution."

def description (r : Report) (strict color : Bool) (depth : Nat) : String :=
  Config.redact (explain r color depth ++ "\n\n" ++ advice strict)

def reportFile (r : Report) (strict : Bool) (depth : Nat) : String :=
  "# npm resolution error report\n\n" ++ description r strict false depth

def document (evidence : Evidence) (strict : Bool) (logfile : Option String) : String :=
  "'Log files:\n" ++ Config.redact (logfile.getD "") ++ "\n\n" ++
    reportFile evidence.file strict evidence.depth ++ "\n"

inductive Publication where
  | saved (path : String)
  | failed (reason : String)

def detail (text : String) : Publication → String
  | .saved path => text ++ "\n\n\nFor a full report see:\n" ++ Config.redact path
  | .failed _ => text

def logDetails (summary : String) (strict : Bool) (r : Report) (publication : Publication) :=
  [("ERESOLVE", summary), ("", ""), ("", description r strict false 4)] ++
    match publication with
    | .saved path => [("", "\n\nFor a full report see:\n" ++ Config.redact path)]
    | .failed _ => []

def failure (cfg : Config.Layers) (summary : String) (strict : Bool) (r : Report)
    (publication : Publication) : Result :=
  let warn := match publication with
    | .saved _ => ""
    | .failed reason =>
      logLines cfg "warn" ("Could not write error message to eresolve-report.txt due to " ++ Config.redact reason)
  let message := detail (description r strict cfg.logColor 4) publication
  let title := paint cfg.logColor "94" "39"
  let error := logLines cfg "error"
  { exitCode := 1, errorCode := "ERESOLVE"
    stdout := if cfg.flag "json" then jsonError "ERESOLVE" summary message else ""
    stderr := warn ++ error (title "code" ++ " ERESOLVE") ++ error (title "ERESOLVE" ++ " " ++ summary) ++
      error "" ++ error message ++ exitLog cfg
    errorDetails := logDetails summary strict r publication }

end Vnpm.CLI.PeerReport
