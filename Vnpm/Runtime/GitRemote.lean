import Vnpm.Package.GitModule
import Vnpm.Package.GitRetry
import Vnpm.Runtime.Git
import Vnpm.Runtime.Tarball

namespace Vnpm.Runtime.GitRemote

open CLI Config Package.GitRemote System

/-- Library callers have their own schedule and receive diagnostics before
    the CLI combines the exit code, streams and command into text. -/
structure Observation where
  inspection : Option Inspection := none
  delays : Option (List Nat) := none
  limit : Option Nat := none
  retry : List String → Nat → IO Unit := fun _ _ => pure ()
  failed : List String → UInt32 → String → String → Bool → IO Unit :=
    fun _ _ _ _ _ => pure ()

private def attempts (o : Observation) (shown : List String) (delays : List Nat)
    (request : IO IO.Process.BinOutput) : IO IO.Process.BinOutput := do
  let start ← IO.monoMsNow
  let attempt ← IO.mkRef 1
  -- As in RetryOperation.retry, check the budget on failure. Never
  -- cancel an in-flight request or reinterpret a successful result.
  let readOnce : ExceptT IO.Process.BinOutput IO IO.Process.BinOutput := do
    let out ← request
    if let some budget := o.limit then
      if Package.GitRetry.retryable out && (← IO.monoMsNow) - start ≥ budget then
        throw out
    return out
  let pause : Nat → IO Unit := fun ms => do
    IO.sleep ms.toUInt32
    attempt.modify (· + 1)
    o.retry (shown.map redact) (← attempt.get)
  match ← (Package.GitRetry.run readOnce (fun ms => liftM (pause ms)) delays).run with
  | .ok out | .error out => return out

private def transfer (cfg : Layers) (u : Endpoint) (dir : FilePath) (inspect : Bool)
    (o : Observation) (hint : Clone := .mirror) (shallow := false) :
    IO (Except Result ByteArray) := do
  let mut env := #[("GIT_CONFIG_NOSYSTEM", some "1"), ("GIT_CONFIG_GLOBAL", some "/dev/null"),
    ("GIT_ALLOW_PROTOCOL", some u.transport.name), ("GIT_TERMINAL_PROMPT", some "0"),
    ("GIT_NO_LAZY_FETCH", some "1"), ("GIT_CEILING_DIRECTORIES", some dir.toString),
    ("HOME", some dir.toString), ("PATH", some "/usr/bin:/bin"), ("LC_ALL", some "C")]
  if u.transport.shell then
    let home := (← IO.getEnv "HOME").getD ""
    let agent ← match o.inspection with
      | some checked => pure checked.agent
      | none => IO.getEnv "SSH_AUTH_SOCK"
    let some options := sshEnvironment home agent |
      return .error (commandError cfg "EGIT" "Git SSH requires absolute HOME and SSH_AUTH_SOCK paths")
    for (key,value) in options do env := env.push (key,some value)
  if u.transport == .https then
    let ca := (o.inspection.bind (·.ca)).getD (cfg.string "cafile")
    if !ca.isEmpty then
      unless Registry.Http.safeValue ca && (← isFile ca) do
        return .error (commandError cfg "EGIT" "Invalid certificate authority file")
      env := env.push ("GIT_SSL_CAINFO", some (← IO.FS.realPath ca).toString)
  let ms := max 1 (HttpClient.number cfg "fetch-timeout" 300000)
  let some delays := o.delays <|> Package.GitRetry.schedule (Package.GitRetry.read cfg) |
    return .error (commandError cfg "" "minTimeout is greater than maxTimeout")
  let operation := if inspect then listArgs u else args u hint shallow
  let readOnce := IO.Process.binOutput {
    cmd := "/usr/bin/timeout", cwd := some dir, inheritEnv := false, env,
    args := #["--kill-after=5", toString ((ms + 999) / 1000), "/usr/bin/git"] ++ operation }
    (some ByteArray.empty)
  let shown := if inspect then ["--no-replace-objects", "ls-remote", u.url] else operation.toList
  let output ← attempts o shown delays readOnce
  if output.exitCode == 124 then
    return .error (commandError cfg "ETIMEDOUT" "Git fetch timed out")
  if output.exitCode != 0 then
    let message := (String.fromUTF8? output.stderr).getD ""
    let connection := Package.GitRetry.connection message
    -- Report the public ls-remote invocation. On a clone failure retain
    -- the actual bare-store arguments and never invent an npm worktree.
    if connection || message.contains "The requested URL returned error: 5" ||
        message.contains "The requested URL returned error: 4" ||
        message.contains ("repository '" ++ u.url ++ "/' not found") then
      let stdout := (String.fromUTF8? output.stdout).getD ""
      o.failed (shown.map redact) output.exitCode (redact stdout.trimAscii.toString)
        (redact message.trimAscii.toString) connection
      return .error (Git.failure cfg "git" shown ⟨output.exitCode, "", message⟩ connection)
    return .error (commandError cfg "EGIT" ("Failed to fetch Git repository " ++ u.url))
  return .ok output.stdout

abbrev Run := ExceptT Result IO

private def inspect (cl : HttpClient.Client) (u : Endpoint) (dir : FilePath) (o : Observation) :
    Run (List Package.GitSource.Ref) := do
  let now ← IO.monoMsNow
  if let some raw ← cl.gitRefs.modifyGet (access · u now) then
    if let some rows := references raw then return rows
  let bytes ← ExceptT.mk (transfer cl.cfg u dir true o)
  let some raw := String.fromUTF8? bytes | throw (commandError cl.cfg "EGIT" "Invalid Git references")
  let some rows := references raw | throw (commandError cl.cfg "EGIT" "Invalid Git references")
  let received ← IO.monoMsNow
  cl.gitRefs.modify (fun items => insert items u received raw)
  return rows

private def load {α : Type} (cl : HttpClient.Client) (u : Endpoint) (path : FilePath)
    (select : List Package.GitSource.Ref → Run String)
    (use : String → Option String → Run α) (narrow range shallow : Bool) (o : Observation) : Run α := do
  let refs ← inspect cl u path o
  let ref ← select refs
  let hint := if narrow then discovery refs ref range else .mirror
  let _ ← ExceptT.mk (transfer cl.cfg u path false o hint shallow)
  use (path / "store").toString (some (pin refs ref))

/-- The callback reads only the objects. Do not retain the temporary path or
    rely on a remote worktree or local Git configuration. Only explicit
    SSH URLs use the caller's SSH agent, without forwarding it. -/
def withStore {α : Type} (cl : HttpClient.Client) (g : Package.Spec.Git)
    (select : List Package.GitSource.Ref → Run String)
    (use : String → Option String → Run α) (narrow := false) (shallow := false)
    (o : Observation := {}) : Run α := do
  let cfg := cl.cfg
  match repositoryRoute (cfg.flag "offline") g with
  | .error .offline => throw (commandError cfg "ENOTCACHED" "Cannot fetch remote Git repository in offline mode")
  | .error .unsupported => throw (commandError cfg "ENOTSUP" "Unsupported or unsafe Git repository URL")
  | .ok (.localStore dir) => use dir (o.inspection.map (·.commit.text))
  | .ok (.fetch u) =>
    if cl.relay.isSome then
      throw (commandError cfg "ENOTSUP" "Git transport is unavailable through the package reader")
    ExceptT.mk <| IO.FS.withTempDir fun path => do
      let path ← IO.FS.realPath path
      (load cl u path select use narrow g.attrs.range.isSome shallow o).run

private def checkedDir (path : FilePath) : IO Bool := do
  let .ok info ← path.symlinkMetadata.toBaseIO | return false
  return info.type == .dir

/-- No .git file pointing to a different checkout, redirected directory,
    or alternates file underneath an implicitly selected local repository. -/
def storedDirectory (path : FilePath) : IO Bool := do
  let .ok real ← (IO.FS.realPath path).toBaseIO | return false
  if path != real then return false
  let git := path / ".git"
  let store ← match ← git.symlinkMetadata.toBaseIO with
    | .ok info => if info.type == .dir then pure git else return false
    | .error (.noFileOrDirectory ..) => pure path
    | _ => return false
  unless ← checkedDir (store / "objects") do return false
  for name in ["HEAD", "config"] do
    let .ok info ← (store / name).symlinkMetadata.toBaseIO | return false
    unless info.type == .file do return false
  let .error (.noFileOrDirectory ..) ← (store / "commondir").symlinkMetadata.toBaseIO | return false
  let .ok root ← (IO.FS.realPath (store / "objects")).toBaseIO | return false
  if root != store / "objects" then return false
  match ← (store / "objects" / "info" / "alternates").symlinkMetadata.toBaseIO with
  | .error (.noFileOrDirectory ..) => return true
  | _ => return false

/-- A submodule has an exact ID in the parent tree, so a new advertised
    branch list is neither required nor permitted to select a different ID. -/
def withPinned {α : Type} (cl : HttpClient.Client) (child : Package.GitModule.Origin)
    (use : String → Run α) (hint : Clone := .mirror) (shallow := false)
    (o : Observation := {}) : Run α := do
  let cfg := cl.cfg
  match child with
  | .disk anchor dir =>
    unless Package.GitModule.validDisk anchor dir && (← storedDirectory dir) do
      throw (commandError cfg "EGIT" "Invalid local submodule directory")
    use dir
  | .remote u =>
    if cfg.flag "offline" then throw (commandError cfg "ENOTCACHED" "Cannot fetch Git submodule in offline mode")
    if cl.relay.isSome && o.inspection.isNone then
      throw (commandError cfg "ENOTSUP" "Git submodule transport is unavailable through the package reader")
    unless admissible u do throw (commandError cfg "EGIT" "Unsupported Git submodule URL")
    ExceptT.mk <| IO.FS.withTempDir fun path => do
      let path ← IO.FS.realPath path
      match ← transfer cfg u path false o hint shallow with
      | .error err => return .error err
      | .ok _ => (use (path / "store").toString).run

end Vnpm.Runtime.GitRemote
