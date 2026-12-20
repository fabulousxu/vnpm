import Vnpm.Runtime.Linked
import Vnpm.Runtime.RootScripts

namespace Vnpm.Runtime.Reify

open CLI

/-- Run one reification, including the snapshot taken before resolution.
    A named npm link may require two separate commits of this kind. -/
def execute (ctx : Context) : IO Result := do
  let cfg := ctx.cfg
  if cfg.isGlobal then
    if let .error e := Global.validate ctx.change then return commandError cfg e.code e.message
    if !ctx.dry then
      try GlobalLayout.prepare ctx.config.graph.root
      catch e => return commandError cfg "EINSTALL" e.toString
  let snapshot ← if ctx.dry then pure none else do
    match ← (Reify.capture ctx).toBaseIO with
    | .error err => return commandError cfg "EINSTALL" err.toString
    | .ok snap => pure (some snap)
  match ← Reify.resolve ctx with
  | .error err => return err
  | .ok p =>
    let (p,snapshot) ← match ← RootScripts.afterCleanup p snapshot with
      | .error err => return err
      | .ok prepared => pure prepared
    if !cfg.isGlobal && cfg.string "install-strategy" == "linked" then
      return ← Linked.execute p snapshot
    match ← Reify.schedule p with
    | .error err => return err
    | .ok s =>
      if ctx.dry || cfg.flag "package-lock-only" then
        let result ← match ← BundlePlan.complete s with
          | .error err => return err
          | .ok r => pure r
        let s := {s with plan := result.plan}
        match snapshot with
        | none => return ← Reify.finish s result.inventory.tree
        | some snap => return ← Reify.lockOnly s snap result.inventory.tree
      match snapshot with
      | none => Reify.finish s p.tree
      | some snap => Reify.installTree s snap

end Vnpm.Runtime.Reify
