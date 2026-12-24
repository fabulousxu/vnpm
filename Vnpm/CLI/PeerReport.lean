import Vnpm.Graph.PeerReport
import Vnpm.CLI.Explain
import Vnpm.CLI.Diagnostics

namespace Vnpm.CLI.PeerReport

open Vnpm.Graph.PeerReport

def edgeText (row : Json) (color : Bool) (render : Json → String) : String :=
  let origin := row.get "from"
  let isRoot := !Package.Update.truthy (origin.get "name") && !Package.Update.truthy (origin.get "version")
  let message := if isRoot then "the root project" else render origin
  Explain.edgeLabel row color ++ message ++ Explain.repairs row color

def nodeText (color : Bool) (n : Json) : Nat → String
  | 0 => Explain.heading n color
  | depth + 1 =>
    let render := fun child => nodeText color child depth
    let rows := (n.get "dependents").items.map fun dep => edgeText dep color render
    let more := n.text "more"
    let rows := rows ++ (if more.isEmpty then [] else [more]) ++ (n.get "linksIn").items.map render
    let detail := if rows.isEmpty then "" else ("\n" ++ String.intercalate "\n" rows).replace "\n" "\n  "
    Explain.heading n color ++ detail

def explain (r : Report) (color : Bool) (depth : Nat) : String :=
  let relation := fun e => edgeText e color (fun n => nodeText color n (depth - 1))
  let found := match r.current with
    | some n => nodeText color n depth
    | none => relation (r.currentEdge.getD r.edge)
  let conflict := r.peer.map fun n => "\n\nConflicting peer dependency: " ++ nodeText color n depth
  "While resolving: " ++ Explain.heading r.owner color ++ "\nFound: " ++ found ++
    "\n\nCould not resolve dependency:\n" ++ relation r.edge ++ conflict.getD ""

def warning (cfg : Config.Layers) (r : Report) : String :=
  let title := paint cfg.logColor "94" "39" "ERESOLVE"
  logLines cfg "warn" (title ++ " overriding peer dependency") ++
    logLines cfg "warn" (Config.redact (explain r cfg.logColor 2))

def advice (strict : Bool) : String :=
  let flags := if strict then "--no-strict-peer-deps, --force, or --legacy-peer-deps"
    else "--force or --legacy-peer-deps"
  "Fix the upstream dependency conflict, or retry this command with " ++ flags ++
    " to accept an incorrect (and potentially broken) dependency resolution."

def description (r : Report) (strict color : Bool) (depth : Nat) : String :=
  Config.redact (explain r color depth ++ "\n\n" ++ advice strict)

def document (evidence : Evidence) (strict : Bool) (logfile : Option String) : String :=
  "'Log files:\n" ++ Config.redact (logfile.getD "") ++ "\n\n# npm resolution error report\n\n" ++
    description evidence.file strict false evidence.depth ++ "\n"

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
