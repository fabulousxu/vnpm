import Vnpm.Api.PackGitNetwork

namespace Vnpm.Api.PackGitFallback

open Package PackGit PackGitNetwork

/-- Reconstruct the trusted target from the original spec. Neither an
    error body nor a redirect can supply a replacement repository URL. -/
def repository (s : Source) (offline : Bool) (ca cache rules : String)
    (opts : Registry.Pick.Options) (mode : GitRemote.Clone) : Except Api.Error Job := do
  PackStore.location cache
  let u ← select s offline
  if s.pinned.isSome && PackGitStore.pinned s.git && u.transport == .https &&
      (ca.isEmpty || (Pack.absolute ca && Registry.Http.safeValue ca)) then
    return ⟨s,u,cache,rules,opts,ca,mode⟩
  throw unsupported

def recover : Json → Except Api.Error Transfer
  | .arr [.arr [data,.str cache,.str rules,.obj opts,.bool offline,.str ca,mode],value,.bool seen] => do
    let job ← repository (← read data) offline ca cache rules (← PackPick.settings (.obj opts)) (← hint mode)
    transfer job value seen
  | _ => .error invalid

def http (status : Nat) (input : Json) : Except Api.Error Transfer :=
  if 400 ≤ status && status < 600 then recover input else .error invalid

def dispatch : Json → Except Api.Error Transfer
  | .arr [raw,.str status] => do
    let some n := status.toNat? | throw invalid
    http n raw
  | _ => .error invalid

def mismatch : Api.Error :=
  {code := "EGITCHECKOUT",message := "Downloaded Git commit does not match the requested revision"}

def verify (s : Source) (id : GitSource.Id) : Except Api.Error Unit :=
  if s.git.attrs.commit == some id.text then .ok () else .error mismatch

def finish (refs : List GitSource.Ref) (id : GitSource.Id) (packet : Wire.Packet) : Wire.Packet :=
  let mode := GitRemote.discovery refs id.text false
  {packet with metadata := .arr [packet.metadata,selection mode]}

end Vnpm.Api.PackGitFallback
