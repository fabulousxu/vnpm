namespace Vnpm.Package.Hosted

def providers : List (String × String) :=
  [("github", "github.com"), ("gitlab", "gitlab.com"), ("bitbucket", "bitbucket.org"),
    ("gist", "gist.github.com"), ("sourcehut", "git.sr.ht")]

structure Repo where
  provider : String
  host : String
  project : String
  ref : String
  scheme : String
  deriving Repr, BEq

def Repo.shortcut (r : Repo) := r.provider ++ ":" ++ r.project ++ r.ref

def Repo.gitPath (r : Repo) : String :=
  let path := if r.provider == "gist" then (r.project.splitOn "/").getLast?.getD "" else r.project
  path ++ (if r.provider == "sourcehut" then "" else ".git") ++ r.ref

def Repo.https (r : Repo) := "git+https://" ++ r.host ++ "/" ++ r.gitPath

def Repo.render (r : Repo) (repository := false) : String :=
  match r.scheme with
  | "shortcut" => if repository then r.https else r.shortcut
  | "git" => "git://" ++ r.host ++ "/" ++ r.gitPath
  | "ssh" => "git+ssh://git@" ++ r.host ++ "/" ++ r.gitPath
  | _ => r.https

private def paths (project : String) : List String :=
  (project.splitOn "/").filter (!·.isEmpty)

private def parts? (url : String) : Option (String × String × String) := do
  if let [scheme, address] := url.splitOn "://" then
    let host :: path := address.splitOn "/" | none
    let host := (host.dropPrefix "git@").toString
    let (provider, _) ← providers.find? fun p => p.2 == host.toLower
    let name := (scheme.dropPrefix "git+").toString
    guard (["https", "http", "git", "ssh"].contains name)
    return (provider, name, String.intercalate "/" path)
  if let [service, project] := url.splitOn ":" then
    if service.startsWith "git@" then
      let (provider, _) ← providers.find? fun p => p.2 == (service.drop 4).toString
      return (provider, "ssh", project)
    guard (providers.lookup service).isSome
    return (service, "shortcut", project)
  guard (!url.startsWith "." && !url.startsWith "/" && !url.contains '@' &&
    !url.contains ':' && (url.splitOn "/").length == 2)
  return ("github", "shortcut", url)

def parse? (raw : String) : Option Repo := do
  let url :: parts := raw.trimAscii.toString.splitOn "#" | none
  guard (!url.toList.any Char.isWhitespace && !url.contains '?')
  let ref := if parts.isEmpty then "" else "#" ++ String.intercalate "#" parts
  let (provider, scheme, project) ← parts? url
  let host ← providers.lookup provider
  let path := paths project
  if provider == "gist" then guard (!path.isEmpty && path.length ≤ 2)
  else if provider == "gitlab" then guard (path.length ≥ 2)
  else guard (path.length == 2)
  let project := ((String.intercalate "/" path).dropSuffix ".git").toString
  guard (!project.isEmpty && !project.endsWith "/")
  return ⟨provider, host, project, ref, scheme⟩

def normalize (s : String) (repository := false) : String :=
  ((parse? s).map (·.render repository)).getD s

end Vnpm.Package.Hosted
