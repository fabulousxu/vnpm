import Vnpm.Exec.Cache
import Vnpm.Package.GitRemote
import Vnpm.Package.GitRetry

namespace Vnpm.Exec.Git

open Package GitSource

def repo? (dir raw : String) : Option Spec.Git := do
  let spec ← (Spec.parse ⟨dir,"/"⟩ raw).toOption
  let .git git := spec.source | none
  return GitHosted.transport git

structure Grant where
  source : Spec.Git
  pinned : Spec.Git
  inspection : GitRemote.Inspection

def accepts (a : Grant) (g : Spec.Git) : Bool :=
  decide (g = a.source ∨ g = a.pinned)

def confirmed (g : Spec.Git) (sha : GitSource.Id) (address : String) : Bool :=
  verify (g.attrs.commit.getD "") sha && scopedAddress g sha (rawFolder g.attrs) == address

def lookup (entries : List Grant) (git : Spec.Git) : Option GitRemote.Inspection :=
  (entries.find? (accepts · git)).map (·.inspection)

/-- The manifest identifies the inspected directory. The subsequent
    install address is separate because npm drops a bare #path: selector. -/
def pin? (dir : String) (g : Spec.Git) (sha : GitSource.Id) : Option Spec.Git := do
  let pinned ← repo? dir (scopedAddress g sha (installFolder g.attrs))
  guard (pinned.fetch == g.fetch && pinned.attrs.commit == some sha.text &&
    rawFolder pinned.attrs == installFolder g.attrs)
  return pinned

/-- A CLI manifest stores the public address. Verify that it is the
    address calculated from the original request and a complete commit. -/
def inspected (dir : String) (g : Spec.Git) (address : String)
    (refs : List Ref) (agent : Option String) (delays : List Nat) : Option Grant := do
  let observed ← repo? dir address
  let sha ← observed.attrs.commit.bind id?
  guard (verify (g.attrs.commit.getD "") sha && resolved g sha == address)
  let pinned ← pin? dir g sha
  let ssh := if GitRemote.explicitSSH g then agent else none
  let hint := GitRemote.discovery refs sha.text false
  let sourceHint := GitRemote.sourceDiscovery refs g sha
  return ⟨g,pinned,⟨sha,hint,sourceHint,GitRemote.defaultShallow g,delays,none,ssh,none⟩⟩

structure Manifest where
  pkg : Json
  grant : Option Grant := none

/-- Only cache misses selected by the current install plan may use the
    earlier inspection. A workspace may have seen many other commands. -/
def selected (cache : Graph.Map Manifest) (missing : List Need) (add : List String) : List Grant :=
  missing.filterMap fun need => do
    guard (add.contains need.source)
    let item ← cache[need.spec.request.raw]?
    item.grant

end Vnpm.Exec.Git
