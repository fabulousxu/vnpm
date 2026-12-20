import Vnpm.Install.Command
import Vnpm.CLI.ScriptLog

namespace Vnpm.Install.Diagnostics

open CLI Config Graph Resolver

def current (s : Settings) : Json := .obj [("node", .str s.node), ("npm", .str s.npm)]

def engineWarnings (cfg : Layers) (s : Settings) (nodes : List Node) : String :=
  String.join <| nodes.map fun n =>
    let fields := Json.obj [("package", n.pkg.get "_id"), ("required", n.pkg.get "engines"), ("current", current s)]
    Command.warning cfg "EBADENGINE" ("Unsupported engine " ++ Inspect.value (some fields) (cfg.string "color" == "always"))

def unsupported (cfg : Layers) (code label summary detail : String) : Result :=
  let log := ScriptLog.line cfg "error"
  { exitCode := 1, stdout := if cfg.flag "json" then jsonError code summary detail else ""
    stderr := log "code" code ++ log label summary ++ log "notsup" detail ++ exitLog cfg }

def engineError (cfg : Layers) (s : Settings) (n : Node) : Result :=
  let reason := "Not compatible with your version of node/npm: " ++ n.pkg.text "_id" "undefined"
  let detail := reason ++ "\nRequired: " ++ (n.pkg.get "engines").render ++ "\nActual:   " ++ (current s).render
  unsupported cfg "EBADENGINE" "engine" ("Unsupported engine\n" ++ reason) detail

def platformError (cfg : Layers) (s : Settings) (n : Node) : Result := Id.run do
  let fields := [("os",s.host.os), ("cpu",s.host.cpu), ("libc",s.host.libc)]
  let items := fields.filterMap fun (k, v) => do
    let required ← n.pkg.get? k
    if required == .arr [] then none else
    let value := if let .arr arr := required then Json.str (String.intercalate "," (arr.map Inspect.asString))
      else required
    return (k, value, v)
  let expected := Json.obj (items.map fun (key, x, _) => (key,x))
  let actual := Json.obj (items.map fun (key, _, v) => (key,.str v))
  let width := items.foldl (fun w r => max w r.1.length) 0
  let lines := items.flatMap fun (k, x, v) =>
    let pad := String.ofList (List.replicate (width + 1 - k.length) ' ')
    ["Valid " ++ k ++ ":" ++ pad ++ " " ++ Inspect.asString x, "Actual " ++ k ++ ":" ++ pad ++ v]
  let name := n.pkg.text "_id" "undefined"
  let msg := s!"Unsupported platform for {name}: wanted {expected.render} (current: {actual.render})"
  return unsupported cfg "EBADPLATFORM" "notsup" msg (String.intercalate "\n" lines)

end Vnpm.Install.Diagnostics
