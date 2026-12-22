import Vnpm.Api.TreeOptions
import Vnpm.Arborist.Log
import Vnpm.Runtime.Actual

namespace Vnpm.Runtime.ApiFunding

open Vnpm.Api Graph Config

/-- This entry is read-only. Do not authorize a JavaScript extension
    host from an input field or from a project manifest. -/
def options (o : Arborist.Options) (home : String) : Graph.Options :=
  {o.graph home with extension := ⟨o.flag "ignoreExtension",o.arb.text "extensionFile"⟩}

def fields (pkg : Json) :=
  pkg.fields.filter fun (key,_) => ["name","version","funding"].contains key

def outgoing (t : Tree) (n : Node) (rootLink : Bool) : List Json :=
  if n.isRoot && rootLink then []
  else
    let edges := t.edgesOut n.location
    -- Global dependencies are synthesized after scanning the directory.
    -- Scoped children and links need extra reads before they are attached.
    let rank := fun (e : Edge) => ((e.dest.bind t.node?).map Actual.scanRank).getD 0
    let ordered := if n.isRoot && t.opts.global then edges.mergeSort (fun a b => rank a <= rank b) else edges
    ordered.filterMap (fun e => e.dest.map Json.str)

def row (t : Tree) (n : Node) (rootLink : Bool) : Json :=
  .arr [.str n.location,.obj (fields n.pkg),.arr (outgoing t n rootLink),
    (n.link.map Json.str).getD .null,(n.parent.map Json.str).getD .null,
    .bool (t.flagsAt n.location).extraneous]

def snapshot (path : String) (t : Tree) : Result := do
  let some root := t.node? "" | throw invalid
  let link := path != root.realpath
  let workspaces := t.opts.workspaces.map fun (name,dir) => Json.arr [.str name,.str dir]
  return .arr [.str (Workspaces.folderName path),.str path,.str root.realpath,
    .arr workspaces,.arr (t.all.map (row t · link))]

def fsError (code : String) (errno : Int) (reason op path : String) : Api.Error :=
  {code, message := s!"{code}: {reason}, {op} '{path}'",
   details := [("errno",.num ⟨errno,0⟩),("syscall",.str op),("path",.str path)]}

def notDir (op path : String) := fsError "ENOTDIR" (-20) "not a directory" op path

def graphError (root : String) (e : Graph.Error) : Api.Error :=
  let name := if e.message == "must provide string spec" then "TypeError" else Arborist.Log.errorName e.code
  {name, code := e.code, message := e.message, details := Arborist.Log.errorFields root e {}}

def pathError (path : String) : IO Api.Error := do
  for part in (Path.ancestors path).reverse do
    match ← (System.FilePath.mk part).metadata.toBaseIO with
    | .ok _ => continue
    | .error (.inappropriateType ..) => return notDir "lstat" part
    | .error (.noFileOrDirectory ..) =>
      let err ← Actual.brokenLink part
      let target := ((err.message.dropPrefix "ENOENT: no such file or directory, lstat '").dropEnd 1).toString
      return graphError (if err.code == "ENOENT" then target else part) err
    | .error e => return {message := e.toString}
  return graphError path ⟨"ENOENT",s!"ENOENT: no such file or directory, lstat '{path}'"⟩

abbrev Events := IO.Ref (Array Json)

def failedLock (events : Events) (file message : String) : IO Unit :=
  events.modify (·.push (.arr [.str "log",.str "verbose",.str "shrinkwrap",
    .str ("failed to load " ++ file),.str message]))

def observer (events : Events) (path : String) : Actual.Observer where
  lock := fun state => do
    if let some e := state.loadingError then
      failedLock events (if state.opened then state.options.filename else path) e.message
  virtual := events.modify fun log => log ++ #[
    .arr [.str "time",.str "start",.str "arborist:ctor"],
    .arr [.str "time",.str "end",.str "arborist:ctor"]]

def inspect (events : Events) (o : Arborist.Options) (lock : Lockfile.Options)
    (project : String → Tree → Result) : IO Result := do
  let opts := options o ((← IO.getEnv "HOME").getD "")
  let path := opts.root
  let .ok stat ← (System.FilePath.mk path).metadata.toBaseIO | return .error (← pathError path)
  if stat.type != .dir && !opts.global then
    for file in [({hidden := true} : Lockfile.Options),lock] do
      if !file.hidden || !o.flag "forceActual" then
        let err := notDir "open" (Path.absolute path file.filename)
        failedLock events path err.message
  if stat.type != .dir && !opts.extension.ignore then
    let file := if opts.extension.file.isEmpty then ".npm-extension.mjs" else opts.extension.file
    return .error (notDir "open" (Path.absolute path file))
  let result ← loadActual opts lock (o.flag "forceActual") (inventory := true)
    (bare := stat.type != .dir) (observe := observer events path) (ignoreMissing := o.flag "ignoreMissing")
  match result with
  | .ok tree => return project path tree
  | .error e => return .error (graphError path e)

def load (data : Json) (project := snapshot) : IO Result := do
  let o : Arborist.Options := ⟨none,[],"",false,.null,none,data⟩
  let path := data.text "path"
  if !path.startsWith "/" || path.contains '\x00' || Path.absolute "/" path != path then
    return .error invalid
  let .ok lock := o.check | return .error invalid
  let events ← IO.mkRef #[]
  let result ← try inspect events o lock project catch e => pure (.error {message := e.toString})
  return .ok (.arr [.arr (← events.get).toList,answer result])

end Vnpm.Runtime.ApiFunding
