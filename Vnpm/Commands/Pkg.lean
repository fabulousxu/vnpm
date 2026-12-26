import Vnpm.Data.Inspect
import Vnpm.CLI.Run
import Vnpm.CLI.Display
import Vnpm.Package.Query
import Vnpm.Runtime.PackageFile
import Vnpm.Runtime.PackageOrder
import Vnpm.Package.Update
import Vnpm.Runtime.Write
import Vnpm.Package.Fix
import Vnpm.Runtime.Node

namespace Vnpm.Pkg

open Config CLI Package Vnpm.Runtime

def allFields (pkg : Json) : Query.Fields :=
  match pkg with
  | .arr xs => xs.zipIdx.map fun (x, i) => (toString i, some x)
  | .str s => s.toList.zipIdx.map fun (c, i) => (toString i, some (.str (String.singleton c)))
  | _ => pkg.fields.map fun (k, v) => (k, some v)

def text (fields : Query.Fields) (args : List String) (workspace : Option String)
    (color : Bool) : String := Id.run do
  let lead := (workspace.map (· ++ " ")).getD ""
  if let [key] := args then
    if let some (some value) := fields.lookup key then
      if workspace.isSome then return lead ++ Inspect.asString value ++ "\n"
      if let .str s := value then return s ++ "\n"
      return Inspect.value (some value) color 2 ++ "\n"
  return String.join (fields.map fun (k, v) =>
    lead ++ k ++ " = " ++ Inspect.value v color ++ "\n")

def query (pkg : Json) (args : List String) : Except Query.Error Query.Fields :=
  if args.isEmpty then .ok (allFields pkg) else Query.read pkg args

/-- Workspace keys wrap even a falsy query result. An unnamed root emits
    its own fields into the same output buffer as the named children. -/
def buffered (workspace : Option String) (value : Json) : Option Json :=
  match workspace with
  | some key => some (.obj [(key,value)])
  | none => if Update.truthy value then some value else none

def merge (values : List Json) : Except String (Option Json) := do
  if values.isEmpty then return none
  if let some value := values.find? (fun item => !(item matches .obj _)) then return some value
  return some (← CLI.Run.buffer values)

def get (cfg : Layers) (items : List Target) (args : List String) : IO Result := do
  let mut output := ""
  let mut grouped := []
  for item in items do
    let pkg ← match ← readDocument cfg item.path with
      | .error err => return { err with stdout := output ++ err.stdout }
      | .ok file => pure file.content
    let fields ← match query pkg args with
      | .error err =>
        let result := commandError cfg err.code err.message
        return { result with stdout := output ++ result.stdout }
      | .ok fields => pure fields
    if cfg.flag "json" then
      let result := if args.isEmpty then pkg else Query.asJson fields
      if let some value := buffered item.workspace result then
        grouped := Display.redactItem value :: grouped
    else
      if pkg == .null then return commandError cfg "" "Cannot convert undefined or null to object"
      output := output ++ redact (text fields args item.workspace cfg.stdoutColor)
  if cfg.flag "json" then
    match merge grouped.reverse with
    | .error msg => return commandError cfg "" msg
    | .ok (some result) => output := result.render "  " ++ "\n"
    | .ok none => pure ()
  return { stdout := output }

def edit (node : String) (cfg : Layers) (doc : CommandDoc) (items : List Target) (op : Update.Operation)
    (args : List String) : IO Result := do
  if args.isEmpty then return usageError cfg doc "" op.usage.message
  for item in items do
    let file ← match ← readDocument cfg item.path with
      | .error err => return err
      | .ok file => pure file
    let edited := Update.prepare file op args
    let order ← match edited with
      | .error _ => pure none
      | .ok data =>
        match ← Runtime.PackageOrder.tableFor node (Update.dependencyNames (Update.fieldsForUpdate data)) with
        | .error msg => return commandError cfg "" msg
        | .ok order => pure order
    match Update.finish file order edited with
    | .error err =>
      if err.code == "EUSAGE" then return usageError cfg doc "" err.message
      return commandError cfg err.code err.message
    | .ok none => continue
    | .ok (some contents) =>
      if let .error err ← (updateFile file.path file.raw contents).toBaseIO then
        return commandError cfg "" err.toString
  return {}

private def fixOne (cfg : Layers) (builtins : List String) (dir : String)
    (file : Document) : IO Result := do
  if !Update.truthy file.content then return commandError cfg "" "Can not normalize without content"
  let data := Fix.fixBin file.content
  let label := "package-json " ++ Fix.ident file.content ++ " "
  let mut messages := ""
  for (_, v) in (data.get "bin").fields do
    if let .str path := v then
      if !(← (System.FilePath.mk (Path.absolute dir path)).pathExists) then
        messages := messages ++ logLines cfg "warn" (label ++ s!"No bin file found at {path}")
  let fail := fun (msg : String) (warnings : String) =>
    let err := commandError cfg "" msg
    { err with stderr := warnings ++ err.stderr }
  let name ← match Fix.fixName (data.get "name") with
    | .error why => return fail why messages
    | .ok value => pure value
  if builtins.contains name then
    messages := messages ++ logLines cfg "warn" (label ++
      s!"Package name \"{name}\" conflicts with a Node.js built-in module name")
  let version ← match Fix.fixVersion (data.get "version") with
    | .error why => return fail why messages
    | .ok value => pure value
  if let some contents := file.write? (Fix.normalize data name version) then
    if let .error err ← (updateFile file.path file.raw contents).toBaseIO then
      return fail err.toString messages
  return { stderr := messages }

def fix (loaded : Loaded) (items : List Target) : IO Result := do
  let cfg := loaded.config
  let facts ← match ← nodeInfo loaded.ctx with
    | .error err => return commandError cfg "" err
    | .ok facts => pure facts
  let mut out := ""
  for item in items do
    let result ← match ← readDocument cfg item.path with
      | .error err => pure err
      | .ok file => fixOne cfg facts.builtins item.path file
    out := out ++ result.stderr
    if result.exitCode != 0 then return { result with stderr := out }
  return { stderr := out }

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  if cfg.isGlobal then
    return commandError cfg "EPKGGLOBAL" "There's no package.json file to manage on global mode"
  let items ← match ← targets loaded with
    | .error err => return err
    | .ok items => pure items
  match args with
  | "get" :: keys => get cfg items keys
  | "set" :: changes => edit loaded.ctx.nodeExe cfg doc items (.set (cfg.flag "json") (cfg.flag "force")) changes
  | "delete" :: keys => edit loaded.ctx.nodeExe cfg doc items .delete keys
  | "fix" :: _ => fix loaded items
  | _ => return usageError cfg doc

end Vnpm.Pkg
