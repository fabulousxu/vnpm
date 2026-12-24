import Vnpm.Lifecycle.Run
import Vnpm.CLI.ScriptLog
import Vnpm.CLI.Suggest

namespace Vnpm.CLI.Run

open Config Lifecycle.Run

/-- npm run passes the validated node-gyp option to makeSpawnArgs.
    A surviving path array is truthy and is joined by the process layer. -/
def nodeGyp (cfg : Layers) : String :=
  match cfg.get "node-gyp" with
  | some value => if value.truthy then value.render else ""
  | none => ""

def commands := ["prepare", "prepublishOnly", "prepack", "postpack", "dependencies",
  "preinstall", "install", "postinstall", "prepublish", "publish", "postpublish",
  "prerestart", "restart", "postrestart", "prestart", "start", "poststart",
  "prestop", "stop", "poststop", "pretest", "test", "posttest", "preuninstall",
  "uninstall", "postuninstall", "preversion", "version", "postversion"]

/-- lib/utils/display.js merges only the outermost buffered objects.
    Object.assign skips a primitive __proto__ field on the target. When
    every item owns its own numeric index the target is instead an array. -/
def buffer (items : List Json) : Except String Json := do
  if let some arr := items.find? (fun j => match j with | .arr _ => true | _ => false) then return arr
  let fields := items.flatMap (·.fields)
  if !items.isEmpty && items.zipIdx.all (fun (j,i) => (j.get? (toString i)).isSome) then
    let mut values := #[]
    for (k,v) in fields do
      let some i := Json.index? k | continue
      if i >= 1048576 then throw "Invalid string length"
      if i >= values.size then values := values ++ Array.replicate (i+1-values.size) Json.null
      values := values.setIfInBounds i v
    return .arr values.toList
  return Json.object (fields.filter (·.1 != "__proto__"))

def label (pkg : Json) : String :=
  if Package.Update.truthy (pkg.get "_id") then pkg.text "_id"
  else ((pkg.get? "name").map Inspect.asString).getD "undefined"

def pretty (pkg : Json) (scripts : Scripts) (color : Bool) : String := Id.run do
  let (lifecycle, rest) := scripts.partition fun (name, _) => commands.contains name
  let title := fun text => paint color "0" "0" (paint color "1" "22" text)
  let pkgId := "in " ++ paint color "36" "39" (label pkg)
  let lines := fun (xs : Scripts) => String.join (xs.map fun (key,cmd) =>
    "  " ++ key ++ "\n    " ++ paint color "2" "22" cmd ++ "\n")
  let mut out := ""
  if !lifecycle.isEmpty then
    out := title "Lifecycle scripts" ++ " included " ++ pkgId ++ ":\n" ++ lines lifecycle
  if !rest.isEmpty then
    if lifecycle.isEmpty then out := title "Scripts" ++ " available " ++ pkgId ++ " "
    else out := out ++ "available "
    out := out ++ "via `" ++ paint color "34" "39" "npm run" ++ "`:\n" ++ lines rest
  return out

def listing (cfg : Layers) (pkg : Json) (workspace : Option String) (last : Bool) : String := Id.run do
  let scripts := entries pkg
  if cfg.string "loglevel" == "silent" || scripts.isEmpty then return ""
  if cfg.flag "parseable" then
    let lines := scripts.map fun (name,cmd) => String.intercalate ":" (workspace.toList ++ [name,cmd])
    return (String.intercalate "\n" lines).trimAscii.toString ++ "\n"
  let text := pretty pkg scripts cfg.stdoutColor
  return text ++ if last then "" else "\n"

def missing (pkg : Json) (name : String) (member : Bool) : String :=
  let ws := if member then " --workspace=" ++ label pkg else ""
  "Missing script: \"" ++ name ++ "\"" ++ Suggest.hints name pkg ++
    "\n\nTo see a list of scripts, run:\n  npm run" ++ ws

def shellStatus (cfg : Layers) (status : UInt32) : Result :=
  let body := Json.obj [("error", .obj [("code", .num status.toNat), ("summary", .str ""), ("detail", .str "")])]
  {exitCode := status, stdout := if cfg.flag "json" then body.render "  " ++ "\n" else ""}

/-- Workspace failures are reported immediately. The next workspace still
    runs and the process status is the last failure's code. -/
def memberError (cfg : Layers) (pkg : Json) (dir name : String) (last : Bool)
    (pre message : String) : String :=
  logLines cfg "error" ("Lifecycle script `" ++ name ++ "` failed with error:") ++ pre ++
    ScriptLog.line cfg "error" "workspace" (label pkg) ++ ScriptLog.line cfg "error" "location" dir ++
    message ++ if last then "" else "\n"

end Vnpm.CLI.Run
