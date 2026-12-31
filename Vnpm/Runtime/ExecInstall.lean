import Vnpm.Runtime.Exec
import Vnpm.Runtime.CacheLock
import Vnpm.Runtime.PackageOrder
import Vnpm.Runtime.ExecuteInstall
import Vnpm.Runtime.Write

namespace Vnpm.Runtime.ExecCommand

open CLI Config Graph Vnpm.Exec

def confirm (c : Context) (add : List String) (yes : Option Bool) : Run Unit := do
  match consent add yes (← (← IO.getStdin).isTty) (ci c.loaded.ctx.env) with
  | .proceed => pure ()
  | .cancel => throw (commandError c.cfg "" (cancellation add))
  | .warn => Script.diagnostic (Install.Command.warning c.cfg "exec" (notice add))
  | .ask =>
    let readAnswer : IO String := c.loaded.terminal.during do
      Script.standard (Exec.prompt add ++ "(y) ")
      (← IO.getStdin).getLine
    let answer ← readAnswer
    unless accepts answer do throw (commandError c.cfg "" "canceled")

def cacheDir (c : Context) (request : InstallRequest) : IO System.FilePath := do
  let root := System.FilePath.mk (c.cfg.string "cache")
  let ranks ← if needsRanks request.packages then do
      match ← PackageOrder.tableFor c.loaded.ctx.nodeExe request.packages with
      | .ok t => pure t
      | .error e => throw (IO.userError e)
    else pure none
  let some text := rankedKey request.packages ranks |
    throw (IO.userError "Missing npx package collation ranks")
  let id := Binary.hex (← digest .sha512 text.toUTF8)
  let key := (id.take 16).toString
  let _ ← DiskCache.directory root ["_npx",key] true
  return root / "_npx" / key

private def install (c : Context) (doc : CommandDoc) (target : Loaded) (add : List String)
    (inspected : List Exec.Git.Grant) :
    Run Unit := do
  -- Inherit the caller's command environment, not the private cache
  -- prefix or the overrides used only by the installer.
  let _ ← ExceptT.mk (Script.environment c.loaded c.session)
  let change := Install.arguments target "install" add []
  -- Cache directories are not trusted project roots.
  let opts := {Install.input target doc.path with graph.extensionHost := none}
  let start ← IO.monoMsNow
  let base ← ExceptT.mk (Reify.context target doc change opts start none true)
  let ctx := {base with
    scripts := c.session, userConfig := some c.cfg
    session.client.gitInspection := Exec.Git.lookup inspected
    linkRoots := Install.GlobalLayout.directories c.ctx add
    access := Lifecycle.Reify.cacheAccess c.policy}
  let done ← ExceptT.mk (Reify.reify ctx)
  Script.diagnostic done.messages
  if let some e ← Reify.onChanges ctx done then throw e

def save (cfg : Layers) (path : System.FilePath) (packages : List String) : Run Unit := do
  let _ ← DiskCache.pathFor path ["package.json"]
  let file ← ExceptT.mk (readDocument cfg path.toString)
  if let some next := file.write? (cacheRecord packages file.content) then
    updateFile file.path file.raw next

/-- Keep the cache locked from discovery through the final update so
    a waiter rechecks the installation left by the previous owner. -/
private def prepare (c : Context) (doc : CommandDoc) (dir : System.FilePath) (req : InstallRequest) :
    Run (List String) := do
  let root := dir.toString
  let loaded := {c.loaded with config := cacheOptions c.cfg req.self, paths.localPrefix := root}
  let _ ← DiskCache.directory dir ["node_modules"]
  let _ ← DiskCache.pathFor dir ["package.json"]
  let _ ← DiskCache.pathFor dir ["package-lock.json"]
  let tree ← match ← loadActual {graphOptions loaded with extensionHost := none} (inventory := true) with
    | .error e => throw (graphError c.cfg doc.path root e)
    | .ok t => pure t
  let p ← checked c.cfg (plan tree req)
  unless p.add.isEmpty do
    confirm c p.add req.yes
    install c doc loaded p.add (Exec.Git.selected (← c.manifests.get) req.missing p.add)
  save c.cfg dir req.packages
  return p.args

def execute (c : Context) (doc : CommandDoc) (args packages : List String) : IO Result := do
  match ← (decide c args packages).run with
  | .error e => return e
  | .ok (.ready args bins) => run c args bins
  | .ok (.install req) =>
    try
      let dir ← cacheDir c req
      let lock := (dir / "concurrency.lock").toString
      let outcome ← Script.withCleanup c.session (reifying := true) fun session =>
        CacheLock.withLock lock (prepare {c with session} doc dir req).run
      match outcome with
      | none => return commandError c.cfg "ECOMPROMISED" "Lock compromised"
      | some (.error e) => return e
      | some (.ok command) => run c command [(dir / "node_modules" / ".bin").toString]
    catch err => return commandError c.cfg "ENPXCACHE" err.toString

end Vnpm.Runtime.ExecCommand
