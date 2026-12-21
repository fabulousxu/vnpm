import Vnpm.Package.Hosted
import Vnpm.Config.Url

namespace Vnpm.Package.Repository

open Hosted

def root (r : Repo) := "https://" ++ r.host ++ "/" ++ r.project

def treePath (r : Repo) := if r.provider == "bitbucket" then "src" else "tree"

def branch (r : Repo) := Uri.escape (r.ref.dropPrefix "#").toString "\"#$%&+,/:;<=>?@[\\]^`{|}"

def bugsUrl (r : Repo) : Option String :=
  match r.provider with
  | "sourcehut" => none
  | "gist" => some (root r)
  | _ => some (root r ++ "/issues")

def browse (r : Repo) : String :=
  if (branch r).isEmpty then root r
  else if r.provider == "gist" then root r ++ "/" ++ branch r
  else root r ++ "/" ++ treePath r ++ "/" ++ branch r

def docsUrl (r : Repo) : String :=
  browse r ++ if r.provider == "gist" then "" else "#readme"

private def word (c : Char) := c.isAlphanum || c == '_'

def gistFragment (path : String) : String := Id.run do
  if path.isEmpty then return ""
  let chars := path.toLower.toList.dropWhile (!word ·)
  let chars := (chars.reverse.dropWhile (!word ·)).reverse
  let mut result := "#file-"
  let mut sep := false
  for c in chars do
    if c == '/' then continue
    if word c then
      result := result.push c
      sep := false
    else if !sep then
      result := result.push '-'
      sep := true
  return result

def directory (r : Repo) (path : String) : String :=
  let path := (path.dropPrefix "/").toString
  if r.provider == "gist" then browse r ++ gistFragment path
  else
    let rev := if (branch r).isEmpty then "HEAD" else branch r
    root r ++ "/" ++ treePath r ++ "/" ++ rev ++ "/" ++ path

/-- A non-hosted repository contributes only hostname and pathname.
    The npm exception for plain HTTP applies to git+http: alone. -/
def unknown (raw : String) : Option String := do
  let url ← Config.url? raw
  let proto := (url.takeWhile (· != ':')).toString
  let rest := (url.drop (proto.length + 1)).toString
  guard (rest.startsWith "//")
  let addr := (rest.drop 2).toString
  let auth := (addr.takeWhile fun (c : Char) => !"/?#".contains c).toString
  let hostPort := (auth.splitOn "@").getLast?.getD ""
  guard (Config.url? ("https://" ++ hostPort)).isSome
  let host := if hostPort.startsWith "[" then (hostPort.takeWhile (· != ']')).toString ++ "]"
    else (hostPort.takeWhile (· != ':')).toString
  guard (!host.isEmpty && !host.contains '\\')
  let rawPath := ((addr.drop auth.length).takeWhile fun (c : Char) => !"?#".contains c).toString
  let path := if rawPath.isEmpty then "" else Uri.normalizePath rawPath true
  let path := Uri.escape (path.dropSuffix ".git").toString "\"<>^`{}"
  let scheme := if proto.endsWith "git+http" then "http://" else "https://"
  return scheme ++ host ++ path

end Vnpm.Package.Repository
