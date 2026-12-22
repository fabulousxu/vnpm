import Vnpm.Package.Spec.Request
import Vnpm.Package.Hosted

namespace Vnpm.Package.Spec

structure GitAttributes where
  noFragment : Bool := false
  commit : Option String := none
  range : Option String := none
  subdir : Option String := none
  warnings : List String := []
  deriving Repr, DecidableEq

def GitAttributes.add (attrs : GitAttributes) (part : String) : Except Error GitAttributes := do
  let hasCommit := attrs.commit.any (!·.isEmpty)
  let hasRange := attrs.range.any (!·.isEmpty)
  if !part.contains ':' then
    if hasRange then throw ⟨"", "cannot override existing semver range with a committish"⟩
    if hasCommit then throw ⟨"", "cannot override existing committish with a second committish"⟩
    return { attrs with commit := some part }
  let key :: value :: _ := part.splitOn ":" | throw ⟨"", "invalid git fragment"⟩
  match key with
  | "semver" =>
    if hasCommit then throw ⟨"", "cannot override existing committish with a semver range"⟩
    if hasRange then throw ⟨"", "cannot override existing semver range with a second semver range"⟩
    let some raw := Uri.decode value | throw ⟨"", "URI malformed"⟩
    return { attrs with range := some raw }
  | "path" =>
    if attrs.subdir.isSome then throw ⟨"", "cannot override existing path with a second path"⟩
    return { attrs with subdir := some ("/" ++ value) }
  | _ => return { attrs with warnings := attrs.warnings ++ [s!"ignoring unknown key \"{key}\""] }

def gitAttributes (fragment : String) : Except Error GitAttributes :=
  if fragment.isEmpty then .ok { noFragment := true }
  else (fragment.splitOn "::").foldlM GitAttributes.add {}

structure Git where
  save : String
  fetch : Option String
  attrs : GitAttributes
  hosted : Option Hosted.Repo := none
  deriving Repr, BEq, DecidableEq

def fromHosted (repo : Hosted.Repo) : Except Error Git := do
  let attrs ← gitAttributes (repo.ref.dropPrefix "#").toString
  return { save := repo.render, fetch := repo.fetch?, attrs, hosted := some repo }

def gitSchemes := ["git", "git+http", "git+https", "git+rsync", "git+ftp", "git+file", "git+ssh"]

private def scpLocation (url : String) : Option String := do
  guard (url.startsWith "git+ssh://")
  let addr := (url.drop 10).toString
  let user :: host :: rest := addr.splitOn ":" | none
  guard (!user.isEmpty && !(String.intercalate ":" (host :: rest)).isEmpty)
  let port := (host.splitOn "/").headD ""
  guard port.toNat?.isNone
  return addr

private def gitUrl (url scheme : String) : Except Error String := do
  let body := (url.drop (scheme.length + 1)).toString
  let body := if scheme == "git+file" then body.replace "\\" "/" else body
  let scheme := (scheme.dropPrefix "git+").toString
  if !body.startsWith "//" then return scheme ++ ":" ++ body
  let rest := (body.drop 2).toString
  let authority := (rest.takeWhile (fun (c : Char) => !"/?".contains c)).toString
  let host := (authority.splitOn "@").getLast?.getD ""
  let port := (host.splitOn ":").getLast?.getD ""
  if host.toList.any SemVer.whitespace || (host.contains ':' && !host.endsWith "]" &&
      !port.isEmpty && !port.toNat?.any (· ≤ 65535)) then throw ⟨"ERR_INVALID_URL", "Invalid URL"⟩
  let tail := (rest.drop authority.length).toString
  let path := (tail.takeWhile (· != '?')).toString
  let query := (tail.drop path.length).toString
  let path := if path.isEmpty then "" else Uri.normalizePath path true
  let authority := if scheme == "file" && authority.endsWith ":" then authority.toLower
    else (authority.dropSuffix ":").toString
  return scheme ++ "://" ++ authority ++ Uri.escape path "\"<>`{}" ++ Uri.escape query "\"<>"

def fromGitUrl (spec scheme : String) : Except Error Git := do
  let base :: parts := spec.splitOn "#" | throw ⟨"ERR_INVALID_URL", "Invalid URL"⟩
  let fragment := String.intercalate "#" parts
  if let some addr := scpLocation base then
    return { save := spec, fetch := some addr, attrs := ← gitAttributes fragment }
  let attrs ← gitAttributes (Uri.escape fragment "\"<>`")
  let fetch ← gitUrl base scheme
  return { save := spec, fetch := some fetch, attrs }

end Vnpm.Package.Spec
