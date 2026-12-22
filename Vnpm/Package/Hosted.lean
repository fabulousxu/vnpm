import Vnpm.Data.Uri
import Vnpm.SemVer.Version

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
  auth : String := ""
  deriving Repr, BEq, DecidableEq

def Repo.shortcut (r : Repo) := r.provider ++ ":" ++ r.project ++ r.ref

def Repo.https (r : Repo) :=
  if r.provider == "sourcehut" then "https://" ++ r.host ++ "/" ++ r.project ++ r.ref
  else "git+https://" ++ r.auth ++ r.host ++ "/" ++ r.project ++ ".git" ++ r.ref

def Repo.render (r : Repo) (repository := false) : String :=
  let path := r.host ++ "/" ++ r.project ++ ".git" ++ r.ref
  match r.scheme with
  | "shortcut" => if repository then r.https else r.shortcut
  | "git" => "git://" ++ r.auth ++ path
  | "http" | "ssh" => "git+ssh://git@" ++ path
  | _ => r.https

def Repo.fetch? (r : Repo) : Option String :=
  if r.scheme == "shortcut" then none
  else some ((Repo.render { r with ref := "" }).dropPrefix "git+").toString

private def fragment (ref : String) := if ref.isEmpty then "" else "#" ++ ref

private def shortcut (provider path ref : String) : Option Repo := do
  let host ← providers.lookup provider
  let path := (path.dropPrefix "/").toString
  let path := if path.contains '@' then String.intercalate "@" (path.splitOn "@").tail else path
  let path := (path.takeWhile (· != '?')).toString
  let pieces := path.splitOn "/"
  let user ← Uri.decode (String.intercalate "/" pieces.dropLast)
  let project ← Uri.decode (pieces.getLast?.getD "")
  let project := (project.dropSuffix ".git").toString
  let project := if provider == "gist" then project
    else (if user.isEmpty then "null" else user) ++ "/" ++ project
  return { provider, host, project, ref := fragment (← Uri.decode ref), scheme := "shortcut" }

private def allowed (provider scheme : String) : Bool :=
  match provider with
  | "sourcehut" => ["git+ssh", "https"].contains scheme
  | "github" => ["git", "http", "git+ssh", "git+https", "ssh", "https"].contains scheme
  | "gist" => ["git", "git+ssh", "git+https", "ssh", "https"].contains scheme
  | _ => ["git+ssh", "git+https", "ssh", "https"].contains scheme

private def extract (provider path ref : String) : Option (String × String) := do
  let pieces := path.splitOn "/"
  let user := pieces.headD ""
  let project := pieces[1]?.getD ""
  let aux := pieces[2]?.getD ""
  if provider == "gist" then
    guard (aux != "raw" && !(user.isEmpty && project.isEmpty))
    let project := if project.isEmpty then user else project
    return ((project.dropSuffix ".git").toString, ref)
  let (user, project) := if provider == "gitlab" then
      (String.intercalate "/" pieces.dropLast, pieces.getLast?.getD "")
    else (user, project)
  let project := (project.dropSuffix ".git").toString
  guard (!user.isEmpty && !project.isEmpty)
  match provider with
  | "github" => guard (aux.isEmpty || aux == "tree")
  | "bitbucket" => guard (aux != "get")
  | "gitlab" => guard (!path.contains "/-/" && !path.contains "/archive.tar.gz")
  | "sourcehut" => guard (aux != "archive")
  | _ => none
  let ref := if provider == "github" && aux == "tree" then pieces[3]?.getD "" else ref
  return (user ++ "/" ++ project, ref)

private def address (url ref : String) : Option Repo := do
  let (scheme, rest) ← match url.splitOn "://" with
    | [proto, rest] => some (proto.toLower, rest)
    | _ => if url.contains '@' && url.contains ':' then some ("git+ssh", url) else none
  let raw := (rest.takeWhile (· != '?')).toString
  let authHost := (raw.takeWhile (· != '/')).toString
  let user := String.intercalate "@" (authHost.splitOn "@").dropLast
  let hostPort := (authHost.splitOn "@").getLast?.getD ""
  let domain := (hostPort.splitOn ":").headD ""
  let port := (hostPort.drop (domain.length + 1)).toString
  let mut path := (raw.drop (authHost.length + 1)).toString
  if !port.isEmpty && port.toNat?.isNone then
    guard (scheme == "git+ssh" || scheme == "ssh")
    path := port ++ "/" ++ path
  let (provider, host) ← providers.find? fun p => p.2 == (domain.toLower.dropPrefix "www.").toString
  guard (allowed provider scheme)
  let (project, ref) ← extract provider path ref
  let project ← Uri.decode project
  let ref ← Uri.decode ref
  let scheme := (scheme.dropPrefix "git+").toString
  let auth := if !user.isEmpty && provider != "gist" && ["https", "git"].contains scheme then
      user ++ "@" else ""
  return { provider, host, project, ref := fragment ref, scheme, auth }

def parse? (raw : String) : Option Repo := do
  let url :: parts := (SemVer.trim raw).splitOn "#" | none
  let ref := String.intercalate "#" parts
  if !url.startsWith "." && !url.startsWith "/" && !url.endsWith "/" &&
      !url.contains '@' && !url.contains ':' && !url.toList.any SemVer.whitespace &&
      -- hosted-git-info searches for the first slash in the entire
      -- input, while its second-slash check stops at the fragment.
      ((url.splitOn "/").length == 2 || (!url.contains '/' && ref.contains '/')) then
    return ← shortcut "github" url ref
  let name := (url.takeWhile (· != ':')).toString
  if url.contains ':' && (providers.lookup name.toLower).isSome then
    return ← shortcut name.toLower (url.drop (name.length + 1)).toString ref
  address url ref

def normalize (s : String) (repository := false) : String :=
  ((parse? s).map (·.render repository)).getD s

end Vnpm.Package.Hosted
