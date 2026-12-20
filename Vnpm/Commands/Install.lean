import Vnpm.Runtime.Reify

namespace Vnpm.InstallCommand

open CLI Vnpm.Runtime

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  if let some err := Install.Command.validate cfg doc args then return err
  if !Install.Command.dry cfg doc.path then
    return commandError cfg "ENOTSUP" "vnpm currently supports this installation command with --dry-run"
  if !cfg.isGlobal && cfg.string "install-strategy" == "linked" then
    return commandError cfg "ENOTSUP" "vnpm does not yet support the linked install strategy"
  match ← Reify.prepare loaded doc args with
  | .error err => return err
  | .ok ctx =>
    match ← Reify.resolve ctx with
    | .error err => return err
    | .ok p =>
      match ← Reify.schedule p with
      | .error err => return err
      | .ok s => Reify.finish s p.tree

end Vnpm.InstallCommand
