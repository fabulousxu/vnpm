import Vnpm.Package.Spec.Git
import Vnpm.Archive.Tar

namespace Vnpm.Package.GitHosted

open Hosted Spec

/-- Hosts are the literal values assigned by hosted-git-info. A saved sshurl
    denotes the repository identity. Fetching always uses public HTTPS. -/
def https (h : Repo) : String :=
  "https://" ++ h.host ++ "/" ++ h.project ++ (if h.provider == "sourcehut" then "" else ".git")

def endpoint (h : Repo) : Option String := do
  guard (providers.lookup h.provider == some h.host && h.auth.isEmpty &&
         Archive.safePath (h.project.splitOn "/"))
  return https h

/-- Keep npm's serialisation and attributes for comparison and saving.
    Even an unsupported hosted URL cannot fall back to a local path. -/
def transport (g : Git) : Git :=
  match g.hosted with
  | none => g
  | some h => {g with fetch := endpoint h}

def identity (h : Repo) : String :=
  if h.scheme == "https" then "git+" ++ https h
  else "git+ssh://git@" ++ h.host ++ "/" ++ h.project ++ ".git"

def fromSpec (g : Git) : String :=
  (g.hosted.map Repo.shortcut).getD g.save

def pinned (h : Repo) (sha : String) (fixed : Bool) : String :=
  identity h ++ (if fixed then h.ref else "#" ++ sha)

end Vnpm.Package.GitHosted
