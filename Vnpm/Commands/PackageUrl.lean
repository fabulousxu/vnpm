import Vnpm.Package.Url
import Vnpm.Runtime.Diff
import Vnpm.Runtime.OpenUrl
import Vnpm.Runtime.RegistryAPI

namespace Vnpm.PackageUrlCommand

open Vnpm.Runtime RegistryAPI CLI Package.Url

def input (loaded : Loaded) (args : List String) : Run (List String) :=
  requests args (Workspaces.requested loaded.config) fun _ => do
    let members ← take (← targets loaded)
    return members.map Target.path

def display (cfg : Config.Layers) (page : Page) (arg : String) (pkg : Json)
    (terminal : Vnpm.Runtime.Progress.Input) : Run Unit := do
  let url ← take ((resolve page arg pkg).mapError fun e => commandError cfg "" e.message)
  if Config.publicIds url != url then
    throw (commandError cfg "EUNSAFEURL" "Refusing to open a package URL containing credentials")
  let label := Config.publicIds (title page pkg)
  -- npm's input.start flushes pending JSON only on a browser attempt.
  let result ← routeURL cfg url label fun program encoded => do
    let fields ← takeQueued
    if !fields.isEmpty then emit ((Json.object fields).render "  ")
    terminal.during (launchURL cfg label program encoded)
  if result.exitCode != 0 then throw result
  if result.stdout.isEmpty then return
  if cfg.flag "json" then
    let .ok (.obj fields) := Json.parse result.stdout |
      throw (commandError cfg "" "Invalid URL output")
    queue fields
  else emit (result.stdout.dropSuffix "\n").toString

def execute (loaded : Loaded) (page : Page) (args : List String) : Run Result := do
  let specs ← input loaded args
  let cl ← start loaded page.name
  let ctx : Package.Spec.Context := ⟨loaded.paths.localPrefix,loaded.ctx.home⟩
  for arg in specs do
    let req ← take ((Package.Spec.parse ctx arg).mapError fun e => commandError cl.cfg e.code e.message)
    let (packet,notes) ← (DiffSource.manifest cl req true).run.run ""
    log notes
    let data ← take packet
    display cl.cfg page arg data.pkg loaded.terminal
  return {}

def run (loaded : Loaded) (page : Page) (args : List String) : IO Result :=
  RegistryAPI.run (execute loaded page args)

end Vnpm.PackageUrlCommand
