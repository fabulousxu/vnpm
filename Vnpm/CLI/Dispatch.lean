import Vnpm.Proofs.Dispatch
import Vnpm.CLI.Trace
import Vnpm.Runtime.DevEngines
import Vnpm.Runtime.Terminal
import Vnpm.Commands.Run
import Vnpm.Commands.InstallScripts
import Vnpm.Commands.Doctor
import Vnpm.Commands.Install
import Vnpm.Commands.InstallTest
import Vnpm.Commands.Link
import Vnpm.Commands.Patch
import Vnpm.Commands.Rebuild
import Vnpm.Commands.Browse
import Vnpm.Commands.Exec
import Vnpm.Commands.Diff
import Vnpm.Commands.Deprecate
import Vnpm.Commands.DistTag
import Vnpm.Commands.Publish
import Vnpm.Commands.Unpublish
import Vnpm.Commands.Stage
import Vnpm.Runtime.Identity
import Vnpm.Commands.Logout
import Vnpm.Commands.Login
import Vnpm.Commands.Token
import Vnpm.Commands.Profile
import Vnpm.Commands.Audit
import Vnpm.Commands.Membership
import Vnpm.Commands.Access
import Vnpm.Commands.Owner
import Vnpm.Commands.Trust
import Vnpm.Runtime.PackCommand
import Vnpm.Commands.Outdated
import Vnpm.Commands.Search
import Vnpm.Commands.View
import Vnpm.Commands.Ping
import Vnpm.Commands.Cache
import Vnpm.Commands.Sbom
import Vnpm.Commands.Query
import Vnpm.Commands.Explain
import Vnpm.Commands.Fund
import Vnpm.Commands.List
import Vnpm.Commands.Init
import Vnpm.Commands.Version
import Vnpm.Commands.Pkg
import Vnpm.Commands.Config
import Vnpm.CLI.Command
import Vnpm.CLI.Usage
import Vnpm.CLI.Suggest
import Vnpm.Commands.PackageUrl
import Vnpm.Runtime.Manifest
import Vnpm.Runtime.Docs
import Vnpm.Runtime.Completion

namespace Vnpm.CLI

open Vnpm.Config Vnpm.Runtime

def Result.prepend (r : Result) (messages : String) : Result :=
  { r with stderr := messages ++ r.stderr }

def overview (loaded : Loaded) (columns : Option Nat := none) : Result :=
  let cfg := loaded.config
  .output <| Usage.overview (cfg.string "userconfig") loaded.ctx.appRoot (cfg.flag "long")
    (cfg.string "viewer" == "browser") columns (unicode := defaultUnicode cfg) (installed := cfg.toolVersion)

private def search (loaded : Loaded) (terms : List String) : IO Result := do
  let cfg := loaded.config
  let docs ← readDocuments loaded.ctx.appRoot
  return HelpSearch.result terms docs (cfg.flag "long") cfg.stdoutColor

private def runCommand (handler : Handler) (loaded : Loaded) (doc : CommandDoc) (args raw queued : List String)
    (columns : Option Nat) (record : Trace.Event → IO Unit) (snapshot : Layers)
    (scope : InitChannel.Scope) : IO Result := do
  let cfg := loaded.config
  match handler with
  | .install => InstallCommand.run (Install.invocation doc.path snapshot loaded) doc args
  | .installTest => InstallTest.run loaded doc args snapshot
  | .script => RunCommand.run loaded doc args
  | .installScripts => InstallScripts.run loaded doc args
  | .rebuild => RebuildCommand.run loaded doc args
  | .deprecate => DeprecateCommand.run loaded doc args
  | .distTag => DistTagCommand.run loaded doc args
  | .pack => PackCommand.run loaded args
  | .stage => StageCommand.run loaded doc args
  | .whoami => WhoamiCommand.run loaded
  | .logout => LogoutCommand.run loaded
  | .login => LoginCommand.run loaded
  | .token => TokenCommand.run loaded doc args
  | .profile => ProfileCommand.run loaded doc args
  | .audit => AuditCommand.run loaded doc args
  | .membership => MembershipCommand.run loaded doc args
  | .access => AccessCommand.run loaded doc args
  | .owner => OwnerCommand.run loaded doc args
  | .trust => TrustCommand.run loaded doc raw queued record
  | .unpublish => UnpublishCommand.run loaded doc args
  | .publish => PublishCommand.run loaded doc args
  | .exec => ExecCommand.run loaded doc args
  | .explore => BrowseCommand.explore loaded doc args
  | .edit => BrowseCommand.edit loaded doc args
  | .link => LinkCommand.run loaded doc args
  | .patch => PatchCommand.run loaded doc args
  | .config => ConfigCommand.run loaded doc args
  | .init => InitCommand.run scope loaded doc args raw
  | .explain => ExplainCommand.run loaded doc args
  | .query => QueryCommand.run loaded doc args
  | .cache => CacheCommand.run loaded doc args
  | .ping => Ping.run loaded
  | .view => ViewCommand.run loaded args
  | .searchRegistry => SearchCommand.run loaded args
  | .outdated => OutdatedCommand.run loaded args
  | .diff => DiffCommand.run loaded doc args
  | .doctor => DoctorCommand.run loaded args
  | .sbom => SbomCommand.run loaded doc
  | .bugs => PackageUrlCommand.run loaded .bugs args
  | .docs => PackageUrlCommand.run loaded .docs args
  | .repo => PackageUrlCommand.run loaded .repo args
  | .fund => Fund.run loaded args
  | .listing => ListCommand.run loaded doc args
  | .pkg => Pkg.run loaded doc args
  | .version => VersionCommand.run loaded doc args
  | .completion => complete loaded args
  | .root => return .output loaded.moduleDir
  | .prefixPath => return .output loaded.prefixPath
  | .helpSearch =>
    if args.isEmpty then return usageError cfg doc
    search loaded args
  | .help =>
    let (sect, topics) := Help.topics args
    if topics.isEmpty then return overview loaded columns
    if let [raw] := topics then
      let pages ← readPages loaded.ctx.appRoot
      if let some page := Help.select sect raw pages then
        let action := Help.viewer cfg loaded.ctx.appRoot page
        match action with
        | .print _ => return ← view cfg action
        | _ => return ← loaded.terminal.during (view cfg action)
    search loaded topics

inductive Action where
  | done (result : Result)
  | unknown (raw : String)
  | command (handler : Handler) (target : CommandDoc) (args : List String) (cfg : Layers)

structure Decision where
  action : Action
  messages : String := ""

/-- Query sets json after BaseCommand has validated the configuration and
    rejected conflicting workspace switches. The workspace dispatch and
    unknown-option checks already observe this setting, even with --no-json. -/
def Handler.configure (handler : Handler) (cfg : Layers) : Layers :=
  match handler with
  | .query =>
    let layer := cfg.atSource .cli
    cfg.set .cli {layer with bindings := ("json", .flag true) :: layer.bindings}
  | _ => cfg

theorem query_config_other (cfg : Layers) (key : String) (other : key ≠ "json") :
    (Handler.configure .query cfg).get key = cfg.get key := by
  have same (source : Source) :
      (Handler.configure .query cfg).read source key = cfg.read source key := by
    cases source <;> simp [Handler.configure, Layers.read, Layers.set, List.lookup, beq_eq_false_iff_ne.mpr other]
  unfold Layers.get Layers.find
  generalize priority = sources
  suffices (Handler.configure .query cfg).selectFrom key sources = cfg.selectFrom key sources by
    rw [this]
  induction sources with
  | nil => rfl
  | cons s ss ih => rw [Layers.selectFrom, Layers.selectFrom, same, ih]

theorem query_global_workspaces (cfg : Layers)
    (globalMode : cfg.isGlobal = true) (all : cfg.flag "workspaces" = true) :
    (workspaceError? (Handler.configure .query cfg) true false).map (fun r => (r.exitCode, r.stdout)) =
      some (1, jsonError "" "Workspaces not supported for global packages") := by
  have ws : (Handler.configure .query cfg).flag "workspaces" = true := by
    simpa only [Layers.flag, Layers.enabled, query_config_other _ "workspaces" (by decide)] using all
  have g : (Handler.configure .query cfg).isGlobal = true := by
    simpa only [Layers.isGlobal, Layers.enabled, Layers.string, query_config_other _ "global" (by decide),
      query_config_other _ "location" (by decide)] using globalMode
  have json : (Handler.configure .query cfg).flag "json" = true := by rfl
  simp [workspaceError?, Workspaces.requested, ws, g, commandError, json]

private def execute (loaded : Loaded) (args : Argv) (columns : Option Nat) : Decision := Id.run do
  let raw := args.command.head?.getD ""
  if raw.isEmpty then return { action := .done { overview loaded columns with exitCode := 1 } }
  match resolved : resolve? raw with
  | none => return { action := .unknown raw }
  | some name =>
    let doc := (lookupDoc? "" name).get (resolved_doc resolved)
    let (validation, checked) := validateCommand loaded doc
    let cfg ← match checked with
      | .ok validated => pure validated
      | .error err => return ⟨.done err, validation⟩
    if let some err := workspaceConflict? cfg then return ⟨.done err, validation⟩
    let initial := validation ++
      (if doc.ownDefinitions || !doc.children.isEmpty then "" else optionMessages cfg args)
    match routed : route (Trace.requestsUsage cfg args) doc raw args.command.tail with
    | .help target parent => return ⟨.done (.output (Usage.command target parent (unicode := defaultUnicode cfg))), initial⟩
    | .invalid target parent reason => return ⟨.done (usageError cfg target parent reason), initial⟩
    | .run target rest =>
      have lookup : lookupDoc? "" name = some doc := (Option.some_get _).symm
      let handler := (handler? target.path).get (route_has_handler lookup routed)
      let cfg := handler.configure cfg
      if let some err := workspaceError? cfg target.workspaces target.ignoreImplicitWorkspace then
        return ⟨.done err, initial⟩
      return ⟨.command handler target rest cfg, initial⟩

private def flattenError (cfg : Layers) (why : SetupIssue) : Decision :=
  { action := .done { exitCode := why.exitCode, stdout := if cfg.flag "json" then jsonError why.code why.message else "" } }

def prepare (loaded : Loaded) (args : Argv) (columns : Option Nat := none)
    (cooked : List String := []) : Decision := Id.run do
  let cfg := loaded.config
  if let some why := setupFailure loaded then return flattenError cfg why
  let mut messages := configMessages loaded
  if args.isVersion then return ⟨.done (.output cfg.toolVersion), messages⟩
  if let some source := misplacedExtension cfg then
    let why := "`extension-file` may only be set in project config or on the command line, " ++
      s!"not from {source.label} config"
    return ⟨.done (commandError cfg "ENPMEXTENSIONCONFIG" why), messages⟩
  if LogLimit.read cfg == .invalid then
    let text := Validation.conversionError
    let detail := Trace.terminal cfg (Trace.event .verbose "stack" ("TypeError: " ++ text))
    return ⟨.done (commandError cfg "" text), messages ++ detail⟩
  if let some value := invalidLogs? cfg then
    let issue := SetupIssue.pathType "paths[0]" value
    let detail := Trace.terminal cfg (Trace.event .verbose "stack" (Trace.typeMessage issue))
    return ⟨.done (commandError cfg issue.code issue.message), messages ++ detail⟩
  -- A trace session has already recorded and displayed these events on
  -- either side of npm:load. The fast path has no such session.
  if cfg.traceId.isNone then
    let events := (Trace.forceEvent? cfg).toList ++ (Trace.dashEvent? args cooked).toList
    messages := messages ++ String.join (events.map (Trace.terminal cfg))
  let next := execute loaded args columns
  return { next with messages := messages ++ next.messages }

/-- A configuration flattening failure cannot enter a command, including
    a version shortcut. A display or conversion error can take precedence. -/
theorem failed_flatten_stops (loaded : Loaded) (args : Argv) (why : String)
    (failed : loaded.config.flattenFailure = some why) (columns : Option Nat := none)
    (cooked : List String := []) :
    ∃ issue, setupFailure loaded = some issue ∧ prepare loaded args columns cooked =
      { action := .done { exitCode := issue.exitCode, stdout :=
          if loaded.config.flag "json" then jsonError issue.code issue.message else "" } } := by
  obtain ⟨msg,issue⟩ := Option.isSome_iff_exists.mp (setupFailure_flatten loaded why failed)
  refine ⟨msg,issue,?_⟩
  simp only [prepare,issue,flattenError]
  rfl

/-- The cooked arguments used to hide diagnostic values never influence
    command selection or the result of any pre-dispatch failure. -/
theorem prepare_action_cooked (loaded : Loaded) (args : Argv)
    (columns : Option Nat) (cooked : List String) :
    (prepare loaded args columns cooked).action = (prepare loaded args columns).action := by
  simp only [prepare, Id.run]
  repeat' first | rfl | split

def dispatch (scope : InitChannel.Scope) (loaded : Loaded) (args : Argv) (raw cooked : List String)
    (nested : Trace.Event → IO Unit := fun _ => pure ()) : IO Result := do
  let columns ← Terminal.stdoutColumns loaded.config.streams.stdoutTTY
  let decision := prepare loaded args columns cooked
  let result ← match decision.action with
    | .done result => pure result
    | .unknown raw => do
      let pkg ← readPackage loaded.paths.localPrefix
      pure <| Suggest.unknownCommand raw (pkg.toOption.getD .null) loaded.config
    | .command handler target rest cfg => do
      -- Timers start at load time, before command validation can coerce the switch.
      let snapshot := loaded.config
      let timing := loaded.config.flag "timing"
      let loaded := {loaded with config := cfg.scriptOptions snapshot target.path}
      let review ← Runtime.DevEngines.before loaded
      if review.exitCode != 0 then return review.prepend decision.messages
      let allowed := if target.ownDefinitions then
          (Usage.flags target).flatMap fun d => d.key :: d.aliases
        else []
      let (messages, invalid) := if target.skipConfigValidation then ("", none)
        else unknownConfigs cfg allowed
      let before := decision.messages ++ review.stderr ++ messages
      if let some e := invalid then return e.prepend before
      Script.diagnostic before
      let run := runCommand handler loaded target rest raw args.warnings columns nested snapshot scope
      if ["get", "set"].contains target.name && timing then
        let start ← IO.monoMsNow
        let r ← run
        nested (Trace.timed "command:config" start (← IO.monoMsNow))
        return r
      -- Stage validates the position count before starting the inner timer.
      -- Definitions-based commands do so after scanning their own flags.
      let extraStage := handler == .stage && target.name != "list" && !rest.tail.isEmpty
      if !target.parent.isEmpty && !target.ownDefinitions && !extraStage then
        let start ← IO.monoMsNow
        let r ← run
        nested (Trace.timed ("command:" ++ target.path.replace " " ":") start (← IO.monoMsNow))
        return r
      return ← run
  return result.prepend decision.messages

end Vnpm.CLI
