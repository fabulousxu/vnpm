import Vnpm.Proofs.Dispatch
import Vnpm.Runtime.DevEngines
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

def overview (loaded : Loaded) : Result :=
  let cfg := loaded.config
  .output <| Usage.overview (cfg.string "userconfig") loaded.ctx.appRoot (cfg.flag "long")
    (cfg.string "viewer" == "browser") (unicode := defaultUnicode cfg) (installed := cfg.toolVersion)

private def search (loaded : Loaded) (terms : List String) : IO Result := do
  let cfg := loaded.config
  let docs ← readDocuments loaded.ctx.appRoot
  return HelpSearch.result terms docs (cfg.flag "long") cfg.stdoutColor

private def runCommand (handler : Handler) (loaded : Loaded) (doc : CommandDoc) (args raw : List String) : IO Result := do
  let cfg := loaded.config
  match handler with
  | .install => InstallCommand.run loaded doc args
  | .installTest => InstallTest.run loaded doc args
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
  | .trust => TrustCommand.run loaded doc raw
  | .unpublish => UnpublishCommand.run loaded doc args
  | .publish => PublishCommand.run loaded doc args
  | .exec => ExecCommand.run loaded doc args
  | .explore => BrowseCommand.explore loaded doc args
  | .edit => BrowseCommand.edit loaded doc args
  | .link => LinkCommand.run loaded doc args
  | .patch => PatchCommand.run loaded doc args
  | .config => ConfigCommand.run loaded doc args
  | .init => InitCommand.run loaded doc args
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
  | .root => return .output (loaded.paths.modules cfg.isGlobal)
  | .prefixPath => return .output (loaded.paths.base cfg.isGlobal)
  | .helpSearch =>
    if args.isEmpty then return usageError cfg doc
    search loaded args
  | .help =>
    let (sect, topics) := Help.topics args
    if topics.isEmpty then return overview loaded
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

private def execute (loaded : Loaded) (args : Argv) : Decision := Id.run do
  let raw := args.command.head?.getD ""
  if raw.isEmpty then return { action := .done { overview loaded with exitCode := 1 } }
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
    match routed : route (cfg.flag "usage" && args.options.lookup "versions" != some (.flag true)) doc raw args.command.tail with
    | .help target parent => return ⟨.done (.output (Usage.command target parent (unicode := defaultUnicode cfg))), initial⟩
    | .invalid target parent reason => return ⟨.done (usageError cfg target parent reason), initial⟩
    | .run target rest =>
      if let some err := workspaceError? cfg target.workspaces target.ignoreImplicitWorkspace then
        return ⟨.done err, initial⟩
      have lookup : lookupDoc? "" name = some doc := (Option.some_get _).symm
      let handler := (handler? target.path).get (route_has_handler lookup routed)
      return ⟨.command handler target rest cfg, initial⟩

private def flattenError (cfg : Layers) (why : String) : Decision :=
  { action := .done { exitCode := 1, stdout := if cfg.flag "json" then jsonError "" why else "" } }

def prepare (loaded : Loaded) (args : Argv) : Decision := Id.run do
  let cfg := loaded.config
  -- The display cannot initialize if its configured level is unknown.
  if let some level := cfg.get "loglevel" then
    if !((domains.lookup "loglevel").getD []).contains level.render then
      return flattenError cfg "Cannot read properties of undefined (reading 'index')"
  if Config.priority.any (fun src => (loaded.exportConfig.read src "scope").any Config.Value.noPrimitive) then
    return flattenError cfg Config.Validation.conversionError
  if let some why := cfg.flattenFailure then
    return flattenError cfg why
  let mut messages := configMessages loaded
  if args.isVersion then return ⟨.done (.output cfg.toolVersion), messages⟩
  if let some (source, value) := cfg.find "extension-file" then
    if value != .null && ![.cli, .project, .defaults].contains source then
      let why := "`extension-file` may only be set in project config or on the command line, " ++
        s!"not from {source.label} config"
      return ⟨.done (commandError cfg "ENPMEXTENSIONCONFIG" why), messages⟩
  if cfg.flag "force" then
    let key := paint cfg.logColor "94" "39" "using --force"
    messages := messages ++ logLines cfg "warn" (key ++ " Recommended protections disabled.")
  let next := execute loaded args
  return { next with messages := messages ++ next.messages }

/-- A configuration flattening failure cannot enter a command, including
    a version shortcut. A display or conversion error can take precedence. -/
theorem failed_flatten_stops (loaded : Loaded) (args : Argv) (why : String)
    (failed : loaded.config.flattenFailure = some why) :
    ∃ msg, prepare loaded args =
      { action := .done { exitCode := 1, stdout :=
          if loaded.config.flag "json" then jsonError "" msg else "" } } := by
  cases level : loaded.config.get "loglevel" with
  | none =>
    cases scope : Config.priority.any (fun src =>
        (loaded.exportConfig.read src "scope").any Config.Value.noPrimitive) <;>
      simp only [prepare,level,scope,failed,Bool.false_eq_true,ite_false,ite_true,flattenError] <;>
      exact ⟨_,rfl⟩
  | some v =>
    cases valid : ((domains.lookup "loglevel").getD []).contains v.render <;>
      cases scope : Config.priority.any (fun src =>
        (loaded.exportConfig.read src "scope").any Config.Value.noPrimitive) <;>
      simp only [prepare,level,scope,valid,failed,Bool.not_false,Bool.not_true,
        Bool.false_eq_true,ite_false,ite_true,flattenError] <;>
      exact ⟨_,rfl⟩

def dispatch (loaded : Loaded) (args : Argv) (raw : List String)
    (nested : String → Nat → Nat → IO Unit := fun _ _ _ => pure ()) : IO Result := do
  let decision := prepare loaded args
  let result ← match decision.action with
    | .done result => pure result
    | .unknown raw => do
      let pkg ← readPackage loaded.paths.localPrefix
      pure <| Suggest.unknownCommand raw (pkg.toOption.getD .null) loaded.config
    | .command handler target rest cfg => do
      let loaded := {loaded with config := cfg}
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
      if ["get", "set"].contains target.name && cfg.flag "timing" then
        let start ← IO.monoMsNow
        let r ← runCommand handler loaded target rest raw
        nested "command:config" start (← IO.monoMsNow)
        return r
      return ← runCommand handler loaded target rest raw
  return result.prepend decision.messages

end Vnpm.CLI
