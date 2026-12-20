import Vnpm.Runtime.InstallTree

namespace Vnpm.InstallCommand

open CLI Vnpm.Runtime

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  let cfg := loaded.config
  if let some err := Install.Command.validate cfg doc args then return err
  if cfg.isGlobal && !Install.Command.dry cfg doc.path then
    return commandError cfg "ENOTSUP" "vnpm does not yet perform global installations"
  if !cfg.isGlobal && cfg.string "install-strategy" == "linked" then
    return commandError cfg "ENOTSUP" "vnpm does not yet support the linked install strategy"
  match ← Reify.prepare loaded doc args with
  | .error err => return err
  | .ok ctx =>
    let snapshot ← if ctx.dry then pure none else do
      match ← (Reify.capture ctx).toBaseIO with
      | .error err => return commandError cfg "EINSTALL" err.toString
      | .ok snap => pure (some snap)
    match ← Reify.resolve ctx with
    | .error err => return err
    | .ok p =>
      match ← Reify.schedule p with
      | .error err => return err
      | .ok s =>
        match snapshot with
        | none => Reify.finish s p.tree
        | some snap =>
          if cfg.flag "package-lock-only" then Reify.lockOnly s snap else Reify.installTree s snap

end Vnpm.InstallCommand
