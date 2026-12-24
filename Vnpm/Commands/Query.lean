import Vnpm.Runtime.Registry
import Vnpm.Runtime.PackageOrder
import Vnpm.Runtime.AuditClient
import Vnpm.Graph.Query.Response
import Vnpm.Runtime.Trees

namespace Vnpm.QueryCommand

open CLI Config Vnpm.Runtime Graph

def expectResults (want : Bool) (count : Nat) : Option String :=
  if want == (count != 0) then none
  else some ("Expected " ++ (if want then "" else "no ") ++ s!"results, got {count}")

def expectation (cfg : Layers) (count : Nat) : Option String := Id.run do
  if let some (.flag expected) := cfg.get "expect-results" then return expectResults expected count
  let some (.number n) := cfg.get "expect-result-count" | return none
  if toString n == toString count then return none
  let plural := if toString n == "1" then "" else "s"
  return some s!"Expected {n} result{plural}, got {count}"

def warn (cfg : Layers) (text : String) : String :=
  logLines cfg "warn" (paint cfg.logColor "94" "39" "query" ++ " " ++ text)

def output (cfg : Layers) (rows : List Json) (warnings : String) : Result :=
  let outcome := expectation cfg rows.length
  let note := (outcome.map (warn cfg)).getD ""
  {stdout := (Json.arr rows).render "  " ++ "\n", stderr := warnings ++ note,
   exitCode := if outcome.isSome then 1 else 0}

def scopes (tree : Tree) (members : List Target) : List String :=
  members.filterMap fun item => do
    if item.workspace.isNone then return ""
    let loc := Path.relative tree.opts.root item.path
    guard (loc.isEmpty || (tree.node? loc).any (·.workspace))
    return loc

def lookup (cl : HttpClient.Client) (now : Int) : Query.Lookup IO := fun name => do
  let warning := fun detail => warn cl.cfg ("could not retrieve packument for " ++ name ++ ": " ++ detail)
  match Package.Spec.request (some name) "*" with
  | .error e => return (.ok [], warning e.message)
  | .ok target =>
    match ← cl.packument target false with
    | .error e => return (.ok [], e.notice ++ warning e.message)
    | .ok packet =>
      let opts := Registry.ReleasePolicy.options cl.cfg name now cl.platform.node
      return (Query.Updates.releases packet.data opts.before, packet.notice)

def messages (cfg : Layers) (events : Array (Option String)) : String :=
  String.join <| events.toList.map fun event =>
    event.getD (warn cfg "usage of :semver() with no parameters is deprecated")

def advisories (loaded : Loaded) : Query.Advisories (ExceptT CLI.Result IO) :=
  fun events body => do
    let task : RegistryAPI.Run Json := do
      let cl ← RegistryAPI.start loaded "query"
      AuditClient.selector loaded.ctx.nodeExe cl body
    let (answer,out) ← task.run.run {}
    match answer with
    | .error e => throw {e with stderr := messages loaded.config events ++ out.errors ++ e.stderr}
    | .ok data => return (data,out.errors)

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO CLI.Result := do
  let layer := loaded.config.atSource .cli
  let cfg := loaded.config.set .cli {layer with bindings := ("json", .flag true) :: layer.bindings}
  let loaded := {loaded with config := cfg}
  let members ← match ← targets loaded with
    | .error e => return e
    | .ok targets => pure targets
  let opts := graphOptions loaded
  let virtual := cfg.flag "package-lock-only"
  let lockOptions : Lockfile.Options := {requested := (cfg.string "lockfile-version").toNat?}
  let input ← if virtual then loadVirtual opts lockOptions else loadActual opts lockOptions true (inventory := true)
  let tree ← match input with
    | .error e =>
      if virtual then return usageError cfg doc "" "A package-lock.json file is required in package-lock-only mode"
      return graphError cfg "query" opts.root e
    | .ok tree => pure tree
  let query := args.headD ""
  let targets := scopes tree members
  let service ← IO.mkRef none
  let fetch : Query.Lookup IO := fun name => do
    if let some reader := (← service.get) then return ← reader name
    let .ok cl ← HttpClient.client loaded "query" |
      return (.error ⟨"", "Unable to initialize the query registry client"⟩, "")
    let reader := lookup cl (← DiskCache.clock)
    service.set (some reader)
    reader name
  let lookup : Query.Lookup (ExceptT Result IO) := fun name => liftM (fetch name)
  let collate : Query.Collation (ExceptT Result IO) := fun names =>
    liftM (Runtime.PackageOrder.request loaded.ctx.nodeExe .workspace names id)
  let task := Query.response (Query.context tree virtual) lookup targets query
    (some (advisories loaded)) (some collate)
  let (result,state) ← match ← (task.run.run {}).run with
    | .ok data => pure data
    | .error err => return err
  let warnings := messages cfg state.events
  match result with
  | .error e =>
    let err := commandError cfg e.code e.message
    return {err with stderr := warnings ++ err.stderr}
  | .ok rows => return output cfg rows warnings

end Vnpm.QueryCommand
