import Vnpm.Api.PackGitStore
import Vnpm.Runtime.GitSource
import Vnpm.Runtime.ApiTrust
import Vnpm.Runtime.GitArchive
import Vnpm.Runtime.ApiStore

namespace Vnpm.Runtime.ApiGit

open Vnpm.Api

def problem : GitArchive.Failure → Api.Error
  | .invalid message => {code := "TAR_BAD_ARCHIVE",message}
  | .missing => {code := "ENOENT",message := "package.json missing from hosted Git archive"}
  | .malformed message => {code := "EJSONPARSE",message}
  | .git message => {code := "EGIT",message}

def repack (cache home rules : String) (s : GitPrepare.Snapshot) : IO Wire.Reply := do
  unless ← ApiStore.safeParents cache do return .error (ApiStore.failure cache .unsafePath)
  match ← GitPrepare.passive cache home s {globalIgnore := rules} with
  | .error message => return .error {code := "EGIT",message}
  | .ok dir => return Api.Pack.archive dir.entries dir.warnings Runtime.Archive.limit

def hosted (data : Json) (bytes : ByteArray) : IO Wire.Reply := do
  let job ← match PackGit.request data with
    | .error e => return .error e
    | .ok j => pure j
  let entries ← match ← Runtime.Archive.read bytes with
    | .ok entries => pure entries
    | .error message => return .error {code := "TAR_BAD_ARCHIVE",message}
  match GitArchive.snapshot job.source.git job.pin job.source.subdir entries with
  | .error e => return .error (problem e)
  | .ok s =>
    try repack job.cache job.source.home job.rules s
    catch e => return .error {code := "EGIT",message := e.toString}

def cliError (e : CLI.Result) : Api.Error := Id.run do
  let summary := "Could not read Git repository"
  let .ok doc := Json.parse e.stdout | return {code := "EGIT",message := summary}
  let err := doc.get "error"
  return {code := err.text "code" "EGIT",message := err.text "summary" summary}

/-- No user or project configuration is read by the library. The selector
    and its diagnostics use the caller's picker options. -/
def objects (job : PackGitStore.Job) : IO (Except Api.Error GitPrepare.Snapshot) := do
  let some exe ← ApiTrust.node | return .error invalid
  let ctx := {(← Runtime.context) with nodeExe := exe}
  let cfg := (({} : Config.Layers).set .defaults (Config.defaults ctx)).set .cli
    {bindings := [("json",.flag true),("offline",.flag true),("allow-git",.text "all"),
      ("cache",.text (Config.Path.parent job.cache))]}
  let loaded : Loaded := {ctx,config := cfg,paths := ⟨ctx.cwd,ctx.defaultPrefix⟩,exportConfig := cfg}
  let .ok client ← HttpClient.client loaded "pack" | return .error invalid
  let cl := {client with profile := .arborist job.cache}
  let issue ← IO.mkRef (none : Option Api.Error)
  let o : GitSource.Observer := {
    options := some job.picker
    selection := fun doc opts wanted e => issue.set (some (PackGitStore.selection doc opts wanted e))
    missing := fun ref => issue.set (some (PackGitStore.missing ref))}
  let s := job.source
  match ← (GitSource.read cl s.spec s.root (!s.root) o).run with
  | .error e => return .error ((← issue.get).getD (cliError e))
  | .ok snapshot => return .ok snapshot

def store (data : Json) (body : ByteArray) : IO Wire.Reply := do
  if !body.isEmpty then return .error invalid
  let job ← match PackGitStore.request data with
    | .error e => return .error e
    | .ok j => pure j
  try
    unless ← ApiStore.safeParents job.cache do return .error (ApiStore.failure job.cache .unsafePath)
    unless ← GitRemote.storedDirectory job.dir do return .error PackGit.unsupported
    match ← objects job with
    | .error e => return .error e
    | .ok snapshot =>
      if job.source.root then return PackGitStore.metadata job snapshot.revision snapshot.pkg
      repack job.cache job.source.home job.rules snapshot
  catch e => return .error {code := "EGIT",message := e.toString}

end Vnpm.Runtime.ApiGit
