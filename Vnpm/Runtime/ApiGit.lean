import Vnpm.Api.PackGit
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

end Vnpm.Runtime.ApiGit
