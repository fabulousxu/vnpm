import Vnpm.Package.GitRemote
import Vnpm.Runtime.Tarball

namespace Vnpm.Runtime.GitRemote

open CLI Config Package.GitRemote System

private def transfer (cfg : Layers) (u : Endpoint) (dir : FilePath) (inspect : Bool) :
    IO (Except Result ByteArray) := do
  let mut env := #[("GIT_CONFIG_NOSYSTEM", some "1"), ("GIT_CONFIG_GLOBAL", some "/dev/null"),
    ("GIT_ALLOW_PROTOCOL", some u.transport.name), ("GIT_TERMINAL_PROMPT", some "0"),
    ("GIT_NO_LAZY_FETCH", some "1"), ("GIT_CEILING_DIRECTORIES", some dir.toString),
    ("HOME", some dir.toString), ("PATH", some "/usr/bin:/bin"), ("LC_ALL", some "C")]
  if u.transport == .https then
    let ca := cfg.string "cafile"
    if !ca.isEmpty then
      unless Registry.Http.safeValue ca && (← isFile ca) do
        return .error (commandError cfg "EGIT" "Invalid certificate authority file")
      env := env.push ("GIT_SSL_CAINFO", some (← IO.FS.realPath ca).toString)
  let ms := max 1 (HttpClient.number cfg "fetch-timeout" 300000)
  let output ← IO.Process.binOutput {
    cmd := "/usr/bin/timeout", cwd := some dir, inheritEnv := false, env,
    args := #["--kill-after=5", toString ((ms + 999) / 1000), "/usr/bin/git"] ++ (if inspect then listArgs u else args u) }
    (some ByteArray.empty)
  if output.exitCode == 124 then
    return .error (commandError cfg "ETIMEDOUT" "Git fetch timed out")
  if output.exitCode != 0 then
    return .error (commandError cfg "EGIT" ("Failed to fetch Git repository " ++ u.url))
  return .ok output.stdout

abbrev Run := ExceptT Result IO

private def inspect (cl : HttpClient.Client) (u : Endpoint) (dir : FilePath) :
    Run (List Package.GitSource.Ref) := do
  let now ← IO.monoMsNow
  if let some raw := lookup (← cl.gitRefs.get) u now then
    if let some rows := references raw then return rows
  let bytes ← ExceptT.mk (transfer cl.cfg u dir true)
  let some raw := String.fromUTF8? bytes | throw (commandError cl.cfg "EGIT" "Invalid Git references")
  let some rows := references raw | throw (commandError cl.cfg "EGIT" "Invalid Git references")
  cl.gitRefs.modify (fun items => insert items u now raw)
  return rows

private def load {α : Type} (cl : HttpClient.Client) (u : Endpoint) (path : FilePath)
    (select : List Package.GitSource.Ref → Run String)
    (use : String → Option String → Run α) : Run α := do
  let refs ← inspect cl u path
  let ref ← select refs
  let _ ← ExceptT.mk (transfer cl.cfg u path false)
  use (path / "store").toString (some (pin refs ref))

/-- The callback reads only the objects. Do not retain the temporary path or
    rely on a remote worktree, local Git configuration, agents or helpers. -/
def withStore {α : Type} (cl : HttpClient.Client) (g : Package.Spec.Git)
    (select : List Package.GitSource.Ref → Run String)
    (use : String → Option String → Run α) : Run α := do
  let cfg := cl.cfg
  match route (cfg.flag "offline") g with
  | .error .offline => throw (commandError cfg "ENOTCACHED" "Cannot fetch remote Git repository in offline mode")
  | .error .unsupported => throw (commandError cfg "ENOTSUP" "Unsupported or unsafe Git repository URL")
  | .ok (.localStore dir) => use dir none
  | .ok (.fetch u) =>
    ExceptT.mk <| IO.FS.withTempDir fun path => do
      let path ← IO.FS.realPath path
      (load cl u path select use).run

end Vnpm.Runtime.GitRemote
