import Vnpm.Archive.GitTree
import Vnpm.Package.GitRemote
import Vnpm.Registry.Download

namespace Vnpm.Archive.GitArchive

open Package GitTree

def component (s : String) := Uri.escape s "\"#$%&+,/:;<=>?@[\\]^`{|}"

def address (h : Hosted.Repo) : Option String := do
  let ref := component (h.ref.dropPrefix "#").toString
  let base := "https://" ++ h.host ++ "/"
  let path := base ++ h.project
  match h.provider with
  | "github" => return "https://codeload.github.com/" ++ h.project ++ "/tar.gz/" ++ ref
  | "gist" => return "https://codeload.github.com/gist/" ++ h.project ++ "/tar.gz/" ++ ref
  | "bitbucket" => return path ++ "/get/" ++ ref ++ ".tar.gz"
  | "gitlab" => return base ++ "api/v4/projects/" ++ component h.project ++ "/repository/archive.tar.gz?sha=" ++ ref
  | "sourcehut" => return path ++ "/archive/" ++ ref ++ ".tar.gz"
  | _ => none

structure Fixed where
  sha : GitSource.Id
  target : Registry.Download.Target
  deriving Repr

/-- Only a pinned ID at an admitted public Git host authorizes the
    corresponding archive lookup. Network access still needs HTTP dispatch. -/
def fixed (g : Spec.Git) (name : Option String) : Option Fixed := do
  let h ← g.hosted
  let .ok (.fetch _) := GitRemote.route false (GitHosted.transport g) | none
  let sha ← GitSource.id? (← g.attrs.commit)
  let url ← address h
  let resolved := GitSource.resolved g sha
  let label := "git:" ++ (name.map (· ++ "@")).getD "" ++ resolved
  return ⟨sha, {url, origin := GitHosted.fromSpec g, packageId := resolved, label, cacheTarball := false}⟩

def admitted (root : String) (entry : Entry) : Option Item := do
  guard (!entry.directory)
  let name ← relative root entry.path.text
  return ⟨name, if entry.mode &&& 0o111 == 0 then 0o644 else 0o755⟩

structure Contents where
  items : Array Item := #[]
  files : Files := {}

/-- Tar.read has stripped the provider's first path component. Restrict
    the remaining path to the selected subdirectory before any disk write. -/
def collect (subdir : String) (entries : Array Entry) : Except String Contents := do
  let mut out : Contents := {}
  for e in entries do
    unless contained e.path.text do throw "invalid hosted Git member"
    let some item := admitted subdir e | continue
    if out.files.contains item.name then throw "duplicate hosted Git member"
    out := ⟨out.items.push item, out.files.insert item.name e.bytes⟩
  return out

end Vnpm.Archive.GitArchive
