import Vnpm.Api.PackGitFallback
import Vnpm.Api.PackGitRetry
import Vnpm.Api.ArbIdealFetch
import Vnpm.Api.PackGitPrepare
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

private def stage (cache : String) (opts : Json) (s : GitPrepare.Snapshot)
    (trail : Option (List String)) : IO Wire.Reply := do
  let dir ← IO.Process.getCurrentDir
  unless PackGitPrepare.workspace cache dir.toString && (← ApiStore.safeParents dir.toString) &&
      (← dir.readDir).isEmpty && (← Pack.modes dir ["."]) == #[0o700] do
    return .error (ApiStore.failure dir.toString .unsafePath)
  GitPrepare.materialize dir s
  return .ok (PackGitPrepare.operation cache s.authority opts trail)

/-- The wire process only prepares files. The JS caller owns foreground
    descriptors and must finish the install and prepare before pack.tar. -/
def repack (cache rules : String) (source : PackGit.Source) (s : GitPrepare.Snapshot) : IO Wire.Reply := do
  unless ← ApiStore.safeParents cache do return .error (ApiStore.failure cache .unsafePath)
  let opts := source.preparation
  match PackGitPrepare.schedule source.home s.authority opts s.pkg with
  | .error e => return .error e
  | .ok .directory => return ← stage cache opts s none
  | .ok (.install trail) => return ← stage cache opts s (some trail)
  | .ok .passive => pure ()
  match ← GitPrepare.passive cache source.home s {globalIgnore := rules} with
  | .error message => return .error {code := "EGIT",message}
  | .ok dir => return Api.Pack.archive dir.entries dir.warnings Runtime.Archive.limit

def hosted (data : Json) (bytes : ByteArray) : IO Wire.Reply := do
  let job ← match PackGit.request data with
    | .error e => return .error e
    | .ok j => pure j
  let entries ← match ← Runtime.Archive.read bytes with
    | .ok entries => pure entries
    | .error message => return .error (PackGitFallback.archiveError bytes message)
  match GitArchive.snapshot job.source.git job.pin job.source.subdir entries with
  | .error e => return .error (problem e)
  | .ok s =>
    try repack job.cache job.rules job.source s
    catch e => return .error {code := "EGIT",message := e.toString}

def cliError (e : CLI.Result) : Api.Error := Id.run do
  let summary := "Could not read Git repository"
  let .ok doc := Json.parse e.stdout | return {code := "EGIT",message := summary}
  let err := doc.get "error"
  return {code := err.text "code" "EGIT",message := err.text "summary" summary}

/-- No user or project configuration is read by the library. The selector
    and its diagnostics use the caller's picker options. -/
def objects (s : PackGit.Source) (cache : String) (picker : Registry.Pick.Options)
    (net : Option PackGitNetwork.Transfer := none) (recover := false)
    (transport : GitRemote.Observation := {}) :
    IO (Except Api.Error (GitPrepare.Snapshot × List Package.GitSource.Ref)) := do
  let some exe ← ApiTrust.node | return .error invalid
  let ctx := {(← Runtime.context) with nodeExe := exe}
  let cfg := (({} : Config.Layers).set .defaults (Config.defaults ctx)).set .cli
    {bindings := [("json",.flag true),("offline",.flag net.isNone),("allow-git",.text "all"),
      ("cache",.text (Config.Path.parent cache)),("cafile",.text ((net.map (·.job.ca)).getD ""))]}
  let loaded : Loaded := {ctx,config := cfg,paths := ⟨ctx.cwd,ctx.defaultPrefix⟩,exportConfig := cfg}
  let .ok client ← HttpClient.client loaded "pack" | return .error invalid
  let cl := {client with profile := .arborist cache}
  let issue ← IO.mkRef (none : Option Api.Error)
  let refs ← IO.mkRef []
  let o : GitSource.Observer := {
    transport
    follow := (net.filter (·.reuse)).map (·.job.hint)
    shallow := net.any (·.shallow)
    objectsOnly := recover
    narrow := net.isSome
    advertise := refs.set
    options := some picker
    selection := fun doc opts wanted e => issue.set (some (PackGitStore.selection doc opts wanted e))
    missing := fun ref => issue.set (some (PackGitStore.missing ref))}
  match ← (GitSource.read cl s.spec s.root (recover || !s.root) o).run with
  | .error e => return .error ((← issue.get).getD (cliError e))
  | .ok snapshot => return .ok (snapshot,← refs.get)

def store (data : Json) (body : ByteArray) (manifestOnly := false) : IO Wire.Reply := do
  if !body.isEmpty then return .error invalid
  let job ← match PackGitStore.request data with
    | .error e => return .error e
    | .ok j => pure j
  if manifestOnly && !job.source.root then return .error invalid
  try
    unless ← ApiStore.safeParents job.cache do return .error (ApiStore.failure job.cache .unsafePath)
    unless ← GitRemote.storedDirectory job.dir do return .error PackGit.unsupported
    match ← objects job.source job.cache job.picker with
    | .error e => return .error e
    | .ok (snapshot,_) =>
      if manifestOnly then
        let id := snapshot.revision
        let addr := PackGitStore.confirm job id (PackGitStore.target job.source id)
        return ArbIdealFetch.git addr snapshot.pkg snapshot.doc.raw
      if job.source.root then return PackGitStore.metadata job snapshot.revision snapshot.pkg
      repack job.cache job.rules job.source snapshot
  catch e => return .error {code := "EGIT",message := e.toString}

/-- Keep library retry diagnostics separate from CLI rendering. Only a
    classified transport failure may replace the generic command error. -/
private def withRetry (s : PackGit.Source) (use : GitRemote.Observation → IO Wire.Reply) :
    IO Wire.Reply := do
  let plan ← match PackGitRetry.plan s.retry with
    | .error e => return .error e
    | .ok plan => pure plan
  let logs ← IO.mkRef (#[] : Array Json)
  let issue ← IO.mkRef (none : Option Api.Error)
  let packet ← use {
    delays := some plan.delays
    limit := plan.limit
    retry := fun args n => logs.modify (·.push (.str (PackGitRetry.notice args n)))
    failed := fun args status stdout stderr connection =>
      issue.set (some (PackGitRetry.failure args status stdout stderr connection))}
  let events := (← logs.get).toList
  match packet with
  | .error e =>
    let error := (← issue.get).getD e
    if events.isEmpty then return .error error
    return .error {error with details := ("gitEvents", .arr events) :: error.details}
  | .ok result =>
    if events.isEmpty then return .ok result
    return .ok {result with metadata := .obj [("gitEvents", .arr events), ("value", result.metadata)]}

def network (data : Json) (body : ByteArray) (manifestOnly := false) : IO Wire.Reply := do
  if !body.isEmpty then return .error invalid
  let action ← match PackGitNetwork.dispatch data with
    | .error e => return .error e
    | .ok j => pure j
  let job := action.job
  if manifestOnly && !job.source.root then return .error invalid
  try
    unless ← ApiStore.safeParents job.cache do return .error (ApiStore.failure job.cache .unsafePath)
    withRetry job.source fun transport => do
      match ← objects job.source job.cache job.picker (some action) false transport with
      | .error e => return .error e
      | .ok (snapshot,refs) =>
        if manifestOnly then
          let id := snapshot.revision
          let addr := PackGitNetwork.confirm job id (PackGitStore.target job.source id)
          return ArbIdealFetch.git addr snapshot.pkg snapshot.doc.raw
        if job.source.root then return PackGitNetwork.metadata job refs snapshot.revision snapshot.pkg
        repack job.cache job.rules job.source snapshot
  catch e => return .error {code := "EGIT",message := e.toString}

def fallback (data : Json) (body : ByteArray) : IO Wire.Reply := do
  let action ← match PackGitFallback.fallback data body with
    | .error e => return .error e
    | .ok j => pure j
  let job := action.job
  try
    unless ← ApiStore.safeParents job.cache do return .error (ApiStore.failure job.cache .unsafePath)
    withRetry job.source fun transport => do
      match ← objects job.source job.cache job.picker (some action) true transport with
      | .error e => return .error e
      | .ok (snapshot,refs) =>
        if let .error e := PackGitFallback.verify job.source snapshot.revision then return .error e
        let out ← repack job.cache job.rules job.source snapshot
        return out.map (PackGitFallback.finish refs snapshot.revision)
  catch e => return .error {code := "EGIT",message := e.toString}

end Vnpm.Runtime.ApiGit
