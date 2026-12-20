import Vnpm.Commands.Completion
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

def complete (loaded : Loaded) (args : List String) : IO CLI.Result := do
  let some cursor := Completion.cursor? loaded.ctx.env args |
    return { stdout := Completion.script }
  let respond := Completion.output cursor.fragment
  match Completion.plan cursor with
  | .error message => return CLI.commandError loaded.config "" message
  | .ready items => return respond items
  | .pages => return respond (Completion.pageNames (← readPages loaded.ctx.appRoot))
  | .installed => return respond (← installed loaded cursor)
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
