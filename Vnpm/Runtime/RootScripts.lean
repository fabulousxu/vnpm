import Vnpm.Lifecycle.Install
import Vnpm.Runtime.Review
import Vnpm.Runtime.SaveInstall

namespace Vnpm.Runtime.RootScripts

open CLI Reify

def events (ctx : Context) (moment : Lifecycle.Install.Moment) :=
  Lifecycle.Install.events ctx.cmd (ctx.cfg.flag "ignore-scripts") ctx.cfg.isGlobal ctx.change.add moment

/-- Read the current package before each event. An earlier script is allowed
    to generate the input of the following one. -/
def run (ctx : Context) (moment : Lifecycle.Install.Moment)
    (before : IO Unit := pure ()) : IO (Except Result Bool) := do
  let cfg := ctx.cfg
  let dir := ctx.config.graph.root
  let mut started := false
  for event in events ctx moment do
    let pkg ← match ← Script.load cfg dir with
      | .error e => return .error e
      | .ok pkg => pure pkg
    if event == "install" && pkg.get? "scripts" == some .null then
      return .error (commandError cfg "" "Cannot read properties of null (reading 'install')")
    let gyp ← if event == "install" && Lifecycle.Review.considerGyp pkg then
        Review.binding dir
      else pure false
    let some cmd := Lifecycle.Install.script pkg event gyp | continue
    if !started then before
    started := true
    if let .error err ← Script.run ctx.loaded ctx.scripts dir pkg event cmd then return .error err
  return .ok started

/-- When the hook is observable, validated CI cleanup must commit first.
    No new packages are installed yet. The hook can create files in the
    cleaned directory, so rescan it instead of scheduling another cleanup.
    Without a hook retain the atomic, staged cleanup of the ordinary path. -/
def afterCleanup (p : Prepared) (snap : Option Snapshot) :
    IO (Except Result (Prepared × Option Snapshot)) := do
  if (events p.ctx .afterCleanup).isEmpty then return .ok (p,snap)
  Script.diagnostic p.messages
  let p := {p with messages := ""}
  try
    let before := do
      if let some prior := snap then
        Transaction.withSession prior.root fun tx => do
          prior.check
          clean tx p.cleanup
    match ← run p.ctx .afterCleanup before with
    | .error e => return .error e
    | .ok false => return .ok (p,snap)
    | .ok true =>
      let snap ← snap.mapM (·.read Install.Save.hiddenFile)
      return .ok ({p with cleanup := []},snap)
  catch err => return .error (commandError p.ctx.cfg "EINSTALL" err.toString)

end Vnpm.Runtime.RootScripts
