import Vnpm.Data.Inspect
import Vnpm.Package.Query
import Vnpm.Runtime.PackageFile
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
  let name := workspace.getD ""
  let lead := if name.isEmpty then "" else name ++ " "
  if let [key] := args then
    if let some (some value) := fields.lookup key then
      if !name.isEmpty then return lead ++ Inspect.asString value ++ "\n"
      if let .str s := value then return s ++ "\n"
      return Inspect.value (some value) color 2 ++ "\n"
  return String.join (fields.map fun (k, v) =>
    lead ++ k ++ " = " ++ Inspect.value v color ++ "\n")

def query (pkg : Json) (args : List String) : Except Query.Error Query.Fields :=
  if args.isEmpty then .ok (allFields pkg) else Query.read pkg args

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
      if let some name := item.workspace.filter (!·.isEmpty) then
        grouped := (name, result) :: grouped
      else if ![Json.null, .bool false, .str "", .num 0].contains result then
        output := output ++ result.render "  " ++ "\n"
    else
      if pkg == .null then return commandError cfg "" "Cannot convert undefined or null to object"
      output := output ++ text fields args item.workspace (cfg.string "color" == "always")
  if !grouped.isEmpty then output := output ++ (Json.object grouped.reverse).render "  " ++ "\n"
  return { stdout := output }

def edit (cfg : Layers) (doc : CommandDoc) (items : List Target) (op : Update.Operation)
    (args : List String) : IO Result := do
  if args.isEmpty then return usageError cfg doc "" op.usage.message
  for item in items do
    let file ← match ← readDocument cfg item.path with
      | .error err => return err
      | .ok file => pure file
    match Update.plan file op args with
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
  | "set" :: changes => edit cfg doc items (.set (cfg.flag "json") (cfg.flag "force")) changes
  | "delete" :: keys => edit cfg doc items .delete keys
  | "fix" :: _ => fix loaded items
  | _ => return usageError cfg doc

end Vnpm.Pkg
