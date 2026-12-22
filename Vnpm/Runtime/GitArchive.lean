import Vnpm.Archive.GitArchive
import Vnpm.Archive.GitBins
import Vnpm.Runtime.GitPrepare
import Vnpm.Runtime.Tarball

namespace Vnpm.Runtime.GitArchive

open CLI Config HttpClient Vnpm.Archive.GitArchive

abbrev Run := ExceptT Result IO

inductive ResultKind where
  | fallback (notice : String)
  | ready (value : GitPrepare.Snapshot)

inductive Failure where
  | invalid (message : String)
  | missing
  | malformed (message : String)
  | git (message : String)

def Failure.describe (cfg : Layers) : Failure → Result
  | .invalid msg => commandError cfg "TAR_BAD_ARCHIVE" msg
  | .missing => commandError cfg "ENOENT" "package.json missing from hosted Git archive"
  | .malformed msg => CLI.PackageError.malformed cfg msg
  | .git msg => commandError cfg "EGIT" msg

def snapshot (g : Package.Spec.Git) (fixed : Fixed) (subdir : String) (entries : Array Vnpm.Archive.Entry) :
    Except Failure GitPrepare.Snapshot := do
  let contents ← (collect subdir entries).mapError Failure.invalid
  let some content := contents.files["package.json"]? | throw .missing
  let doc ← (Package.decode "package.json" (Utf8.decode content)).mapError Failure.malformed
  let bins ← (Vnpm.Archive.GitBins.discover doc.content (contents.items.map (·.name))).mapError Failure.git
  let pkg := Package.GitSource.manifest g fixed.sha (Package.Normalize.withBins doc.content bins)
  return ⟨doc,pkg,contents.items,contents.files,"",fixed.sha,Package.GitSource.scopedAddress g fixed.sha subdir⟩

def load (cl : Client) (g : Package.Spec.Git) (fixed : Fixed) (subdir : String) :
    Run ResultKind := do
  let cfg := cl.cfg
  let req := fixed.target.request
  let result ← cl.receive req true
  if let .ok r := result then
    if r.status >= 400 then return .fallback ""
  let r ← match RegistryError.check cfg req result with
    | .error e => throw e
    | .ok r => pure r
  unless r.status == 200 do
    throw (commandError cfg "EINVALIDRESPONSE" "Unexpected hosted Git archive response")
  let entries ← match ← Archive.read r.body with
    | .ok entries => pure entries
    | .error msg =>
      if msg.startsWith "unsafe" || msg.contains "exceeds" then
        throw (commandError cfg "TAR_BAD_ARCHIVE" msg)
      return .fallback (warnTar cfg "tar" "TAR_BAD_ARCHIVE: Unrecognized archive format")
  let result ← match snapshot g fixed subdir entries with
    | .ok s => pure s
    | .error err => throw (err.describe cfg)
  let _ ← cl.save req r
  return .ready result

end Vnpm.Runtime.GitArchive
