import Vnpm.Commands.InstalledCompletion
import Vnpm.Commands.CompletionFields
import Vnpm.Commands.View
import Vnpm.Runtime.Actual
import Vnpm.Runtime.AccountCompletion
import Vnpm.Runtime.Docs
import Vnpm.Runtime.Manifest
import Vnpm.Runtime.PackageFacts

namespace Vnpm.Runtime

private def scopedNames (dir : System.FilePath) : IO (List String) := do
  let mut names := #[]
  for name in ← listNames dir do
    if name.startsWith "@" then
      for child in ← listNames (dir / name) do
        names := names.push (name ++ "/" ++ child)
    else names := names.push name
  return names.toList.map (·.replace "\\" "/")

/-- Completion drops the entire provider result on a failed readdir.
    Include every entry, even files, dot directories and dangling links. -/
private def installed (loaded : Loaded) (cursor : Completion.Cursor) : IO (List String) := do
  let global := Completion.globalSelection cursor loaded.config
  let localNames ← if global then pure [] else do
    let .ok names ← (scopedNames (loaded.paths.modules false)).toBaseIO | return []
    pure names
  let .ok globalNames ← (scopedNames (loaded.paths.modules true)).toBaseIO | return []
  return Completion.installed global localNames globalNames

/-- Installation completion reads directory names only. npm treats an
unreadable parent as empty and skips an unreadable sibling individually. -/
private def installFolder (cursor : Completion.Cursor) : IO (List String) := do
  let some query := Completion.folder? cursor.fragment | return []
  let .ok entries ← (listNames query.dir).toBaseIO | return []
  let mut found := []
  for name in query.siblings cursor entries do
    let path := query.path name
    let .ok contents ← (listNames path).toBaseIO | continue
    if Completion.isPackage contents then found := path :: found
  return Completion.uniqueFolder found.reverse

private def deepNames (loaded : Loaded) (cursor : Completion.Cursor) : IO (List String) := do
  let home := loaded.ctx.home
  let global := Completion.globalSelection cursor loaded.config
  let bound := Completion.Deep.limit cursor loaded.config
  let root := Config.Path.parent (loaded.paths.modules true)
  let .ok tree ← loadActual {root, home, global := true} (inventory := true) | return []
  let globals := Completion.Deep.names tree bound
  let locals ← if global then pure [] else do
    let .ok localTree ← loadActual {root := loaded.ctx.cwd, home} (inventory := true) | return []
    pure (Completion.Deep.names localTree bound)
  return Completion.Deep.combine global cursor.fragment globals locals

/-- Complete fields of a specified package. Keep fetch notices even
when npm's completion provider has no usable field list. -/
private def viewFields (loaded : Loaded) (cursor : Completion.Cursor) (raw : String) :
    IO CLI.Result := do
  let ctx : Package.Spec.Context := ⟨loaded.ctx.cwd, loaded.ctx.home⟩
  let .ok spec := Package.Spec.parse ctx raw | return {}
  -- A shell lookup must not start a Git checkout and prepare lifecycle.
  if let .git _ := spec.source then return {}
  let cfg := AccountCompletion.options loaded cursor
  let .ok cl ← HttpClient.client {loaded with config := cfg} "completion" | return {}
  match ← ViewCommand.loadData cl spec with
  | .error e => return {stderr := e.notice}
  | .ok doc =>
    let values := Completion.Fields.fromDocument doc.data (cfg.string "tag")
    return {cursor.output (values.getD []) with stderr := doc.notice}

def complete (loaded : Loaded) (args : List String) : IO CLI.Result := do
  let some cursor := Completion.cursor? loaded.ctx.env args |
    return { stdout := Completion.script }
  let respond := cursor.output
  match Completion.plan cursor with
  | .error message => return CLI.commandError loaded.config "" message
  | .ready items => return respond items
  | .installFolder => return respond (← installFolder cursor)
  | .linkNames =>
    let .ok entries ← (listNames (loaded.paths.modules true)).toBaseIO | return {}
    return respond (Completion.linkNames entries)
  | .fields spec => return ← viewFields loaded cursor spec
  | .pages => return respond (Completion.pageNames (← readPages loaded.ctx.appRoot))
  | .installed => return respond (← installed loaded cursor)
  | .installedDeep => return respond (← deepNames loaded cursor)
  | .owners => return ← AccountCompletion.provide loaded cursor true
  | .packages => return ← AccountCompletion.provide loaded cursor false
  | .scripts =>
    let workspace := (loaded.config.read .defaults "workspace").bind fun
      | .text path => some path
      | _ => none
    let pkg ← readPackage (workspace.getD loaded.paths.localPrefix)
    return respond (Completion.scriptNames (pkg.toOption.getD .null) cursor.fish)
  | .shells =>
    let mut items := []
    for file in [".zshrc", ".bashrc"] do
      if ← isFile (Config.Path.absolute loaded.ctx.home file) then
        items := items ++ [">>,~/" ++ file]
    return respond items

end Vnpm.Runtime
