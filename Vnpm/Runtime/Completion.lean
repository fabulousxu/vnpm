import Vnpm.Commands.Completion
import Vnpm.Runtime.Docs
import Vnpm.Runtime.Manifest

namespace Vnpm.Runtime

def complete (loaded : Loaded) (args : List String) : IO CLI.Result := do
  let some cursor := Completion.cursor? loaded.ctx.env args |
    return { stdout := Completion.script }
  let respond := Completion.output cursor.fragment
  match Completion.plan cursor with
  | .error message => return CLI.commandError loaded.config "" message
  | .ready items => return respond items
  | .pages => return respond (Completion.pageNames (← readPages loaded.ctx.appRoot))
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
