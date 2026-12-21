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
  let contents ← match collect subdir entries with
    | .ok c => pure c
    | .error msg => throw (commandError cfg "TAR_BAD_ARCHIVE" msg)
  let some content := contents.files["package.json"]? |
    throw (commandError cfg "ENOENT" "package.json missing from hosted Git archive")
  let doc ← match Package.decode "package.json" (Utf8.decode content) with
    | .ok d => pure d
    | .error err => throw (CLI.PackageError.malformed cfg err)
  let bins ← match Vnpm.Archive.GitBins.discover doc.content (contents.items.map (·.name)) with
    | .ok value => pure value
    | .error msg => throw (commandError cfg "EGIT" msg)
  let _ ← cl.save req r
  let pkg := Package.GitSource.manifest g fixed.sha (Package.Normalize.withBins doc.content bins)
  return .ready ⟨doc,pkg,contents.items,contents.files,""⟩

end Vnpm.Runtime.GitArchive
